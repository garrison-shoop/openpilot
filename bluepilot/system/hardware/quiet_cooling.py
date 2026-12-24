"""Quieter cooling on the comma 3X: comma's CPU speed cap with a way out when a core fills up, selfdrived on its own
core, and fixed fan speeds.

BluePilot lets the fast cores run at their hardware maximum (hardware.py set_power_save), because card, selfdrived and
controlsd share core 4 and a CAN FD Ford fills it at comma's 1.69 GHz cap (#247). The heat from that runs the 3X's fan
near 100% on long drives. Here the cap goes back, selfdrived moves to core 6 so core 4 has room at the capped speed,
and if a core still fills up the fast cores speed up a step at a time, as far as the hardware maximum.

After Branden Flasch's description of the change on a 3X in an F-150 Lightning (2026-12-21). The comma four has its own
cooling and is left alone.
"""
import os
import time
from collections.abc import Callable

from openpilot.common.hardware import HARDWARE
from openpilot.common.swaglog import cloudlog
from openpilot.common.utils import sudo_read, sudo_write

CPUFREQ = "/sys/devices/system/cpu/cpufreq"

CONTROL_CORE = 4
SELFDRIVED_CORE = 6  # camerad, plannerd and radard; mostly idle


def supported() -> bool:
  return HARDWARE.get_device_type() in ("tici", "tizi")


def selfdrived_core() -> int:
  return SELFDRIVED_CORE if supported() else CONTROL_CORE


def read_idle_ticks() -> dict[int, int]:
  """Idle time of each online core since boot, in clock ticks."""
  idle = {}
  with open("/proc/stat") as f:
    for line in f:
      name, *values = line.split()
      if name.startswith("cpu") and name[3:].isdigit():
        idle[int(name[3:])] = int(values[3]) + int(values[4])  # idle, iowait
  return idle


class CpuSpeedCap:
  """hardwared calls update() on each loop, after set_power_save (which lifts the cap on its way out of power save)."""
  CAP = 1689600     # kHz, comma's own cap
  RAISED = 2092800
  # Core 7 is left out: with an eGPU, modeld polls the USB link there, so the core reads as full with nothing behind.
  WATCHED_CORES = (4, 5, 6)

  WINDOW = 2.       # seconds each reading covers
  FULL = 0.95       # a core this busy has no room left
  FULL_WINDOWS = 2
  ROOM = 0.80       # how busy the busiest core may be at the slower speed for a step down
  ROOM_WINDOWS = 15
  HOLD = 60.        # least seconds at a raised speed

  def __init__(self, clock: Callable[[], float] = time.monotonic, idle: Callable[[], dict[int, int]] = read_idle_ticks) -> None:
    self._clock = clock
    self._idle = idle
    self._tick_rate = os.sysconf("SC_CLK_TCK")
    self._awake = False
    self._failed = False
    self._reset([self.CAP])

  def _reset(self, speeds: list[int]) -> None:
    self._speeds = speeds
    self._level = 0
    self._level_ts = self._clock()
    self._last: tuple[float, dict[int, int]] | None = None
    self._full = 0
    self._room = 0

  @property
  def speed(self) -> int:
    return self._speeds[self._level]

  def update(self, awake: bool) -> None:
    woke = awake and not self._awake
    self._awake = awake
    if not awake or (self._failed and not woke):
      return

    try:
      if woke:
        self._failed = False
        self._wake()
      else:
        self._step()
    except (OSError, ValueError):
      # never take hardwared down over this; it is tried again the next time the comma wakes
      self._failed = True
      cloudlog.exception("CPU speed cap failed")

  def _wake(self) -> None:
    hw_max = int(sudo_read(f"{CPUFREQ}/policy4/cpuinfo_max_freq") or 0)
    self._reset([self.CAP, self.RAISED] + ([hw_max] if hw_max > self.RAISED else []))
    sudo_write(str(self.CAP), f"{CPUFREQ}/policy0/scaling_max_freq")
    self._write()

  def _write(self) -> None:
    sudo_write(str(self.speed), f"{CPUFREQ}/policy4/scaling_max_freq")

  def _busiest(self) -> float | None:
    """How busy the busiest watched core was over the last window, 0 to 1; None until a window has passed."""
    now = self._clock()
    if self._last is not None and now - self._last[0] < self.WINDOW:
      return None
    last, self._last = self._last, (now, self._idle())
    if last is None:
      return None

    # against wall time: on the comma's kernel the fields of a core in /proc/stat don't add up to it (#247)
    ticks = (now - last[0]) * self._tick_rate
    busy = [1. - (self._last[1][c] - last[1][c]) / ticks for c in self.WATCHED_CORES if c in self._last[1] and c in last[1]]
    return max(0., min(1., max(busy))) if busy else None

  def _step(self) -> None:
    busy = self._busiest()
    if busy is None:
      return

    self._full = self._full + 1 if busy >= self.FULL else 0
    has_room = self._level > 0 and busy * self.speed / self._speeds[self._level - 1] < self.ROOM
    self._room = self._room + 1 if has_room else 0

    if self._full >= self.FULL_WINDOWS and self._level < len(self._speeds) - 1:
      self._set_level(self._level + 1, busy)
    elif self._room >= self.ROOM_WINDOWS and self._clock() - self._level_ts >= self.HOLD:
      self._set_level(self._level - 1, busy)

  def _set_level(self, level: int, busy: float) -> None:
    self._level = level
    self._level_ts = self._clock()
    self._full = self._room = 0
    self._write()
    cloudlog.event("CPU speed cap changed", speed=self.speed, busiest_core=round(busy, 2))


class FanSteps:
  """Holds the fan at one of a few speeds, where FanController moves it with every change in temperature.

  Faster as soon as a step's temperature is reached; slower only once it has cooled well below that and the fan has
  been at its speed for a while. Limits are FanController's: 30 to 100% with the ignition on, 0 to 30% with it off.
  """
  # (percent, C at which it starts, C below which it ends)
  ONROAD = ((30, 0., 0.), (50, 70., 64.), (60, 83., 77.), (75, 86., 80.), (100, 90., 84.))
  OFFROAD = ((0, 0., 0.), (30, 65., 57.))
  HOLD = 30.  # least seconds at a speed before a slower one

  def __init__(self, clock: Callable[[], float] = time.monotonic) -> None:
    self._clock = clock
    self._ignition: bool | None = None
    self._step = 0
    self._step_ts = 0.

  def update(self, cur_temp: float, ignition: bool) -> int:
    steps = self.ONROAD if ignition else self.OFFROAD
    now = self._clock()
    reached = max(i for i, (_, start, _) in enumerate(steps) if i == 0 or cur_temp >= start)

    if ignition != self._ignition:
      self._ignition = ignition
      self._step, self._step_ts = reached, now
    elif reached > self._step:
      self._step, self._step_ts = reached, now
    elif self._step > 0 and cur_temp < steps[self._step][2] and now - self._step_ts >= self.HOLD:
      self._step, self._step_ts = self._step - 1, now
    return steps[self._step][0]
