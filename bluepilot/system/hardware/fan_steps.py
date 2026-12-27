"""Fixed fan speeds on the comma 3X.

FanController moves the fan with every change in temperature, which is easier to hear than a steady speed. On the 3X
hardwared holds the fan at one of a few speeds instead. The comma four has its own cooling and is left alone.

After Branden Flasch's description of the fan control on a 3X in an F-150 Lightning (2026-12-21); the temperatures are
this fork's own. The CPU speed cap and selfdrived's core from the same work are upstream's (#838).
"""
import time
from collections.abc import Callable

from openpilot.common.hardware import HARDWARE


def supported() -> bool:
  return HARDWARE.get_device_type() in ("tici", "tizi")


class FanSteps:
  """Holds the fan at one of a few speeds, where FanController moves it with every change in temperature.

  Faster as soon as a step's temperature is reached; slower only once it has cooled well below that and the fan has
  been at its speed for a while. Limits are FanController's: 30 to 100% with the ignition on, 0 to 30% with it off.
  """
  # (percent, C at which it starts, C below which it ends)
  # FanController aims for 77 C and asks for at least 67% there, so the fan can't stay quiet above that
  ONROAD = ((30, 0., 0.), (50, 70., 64.), (75, 77., 71.), (100, 83., 77.))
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
