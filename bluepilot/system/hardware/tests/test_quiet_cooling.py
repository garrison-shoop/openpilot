"""Quieter cooling on the comma 3X (quiet_cooling.py): the CPU speed cap and its steps, selfdrived's core, and the
fan's fixed speeds."""
import os
import unittest
from unittest import mock

from openpilot.bluepilot.system.hardware import quiet_cooling
from openpilot.bluepilot.system.hardware.quiet_cooling import CPUFREQ, CpuSpeedCap, FanSteps

HW_MAX = 2649600
HZ = os.sysconf("SC_CLK_TCK")
BIG, LITTLE = f"{CPUFREQ}/policy4/scaling_max_freq", f"{CPUFREQ}/policy0/scaling_max_freq"


class TestCpuSpeedCap(unittest.TestCase):
  def setUp(self):
    self.now = 100.
    self.idle = dict.fromkeys(range(8), 0.)
    self.written = {}
    self.hw_max = str(HW_MAX)
    write = mock.patch.object(quiet_cooling, "sudo_write", side_effect=lambda val, path: self.written.__setitem__(path, int(val)))
    self.sudo_write = write.start()
    self.addCleanup(write.stop)
    read = mock.patch.object(quiet_cooling, "sudo_read", side_effect=lambda path: self.hw_max)
    read.start()
    self.addCleanup(read.stop)
    self.cap = CpuSpeedCap(clock=lambda: self.now, idle=lambda: {core: int(ticks) for core, ticks in self.idle.items()})

  def run_for(self, seconds, awake=True, **busy):
    """hardwared's 2 Hz loop, with each core named (c4=0.9) that busy and the others idle."""
    for _ in range(round(seconds * 2)):
      self.now += 0.5
      for core in self.idle:
        self.idle[core] += (1. - busy.get(f"c{core}", 0.)) * 0.5 * HZ
      self.cap.update(awake)

  def test_caps_both_clusters_when_awake(self):
    self.run_for(0.5)
    self.assertEqual(self.written, {LITTLE: CpuSpeedCap.CAP, BIG: CpuSpeedCap.CAP})

  def test_power_save_writes_nothing(self):
    self.run_for(30, awake=False, c4=1.)
    self.assertEqual(self.written, {})

  def test_a_busy_core_with_room_stays_capped(self):
    self.run_for(600, c4=0.9, c5=0.85, c6=0.5)
    self.assertEqual(self.written[BIG], CpuSpeedCap.CAP)

  def test_a_short_burst_stays_capped(self):
    self.run_for(10, c4=0.7)
    self.run_for(2, c4=1.)
    self.run_for(10, c4=0.7)
    self.assertEqual(self.written[BIG], CpuSpeedCap.CAP)

  def test_a_full_core_steps_up_then_back_down(self):
    for core in ("c4", "c5", "c6"):
      with self.subTest(core=core):
        self.run_for(7, **{core: 1.})
        self.assertEqual(self.written[BIG], CpuSpeedCap.RAISED)
        self.run_for(40, **{core: 0.5})
        self.assertEqual(self.written[BIG], CpuSpeedCap.RAISED)  # held for a minute
        self.run_for(30, **{core: 0.5})
        self.assertEqual(self.written[BIG], CpuSpeedCap.CAP)

  def test_still_full_goes_on_to_the_hardware_maximum(self):
    self.run_for(20, c4=1.)
    self.assertEqual(self.written[BIG], HW_MAX)
    self.run_for(20, c4=1.)
    self.assertEqual(self.written[BIG], HW_MAX)

  def test_stays_raised_when_the_cap_would_fill_the_core_again(self):
    self.run_for(7, c4=1.)
    self.run_for(600, c4=0.75)  # 93% at the cap
    self.assertEqual(self.written[BIG], CpuSpeedCap.RAISED)

  def test_modeld_polling_an_egpu_does_not_lift_the_cap(self):
    self.run_for(60, c7=1.)
    self.assertEqual(self.written[BIG], CpuSpeedCap.CAP)

  def test_caps_again_after_power_save(self):
    self.run_for(20, c4=1.)
    self.run_for(10, awake=False)
    self.written.clear()  # set_power_save has lifted it
    self.run_for(0.5)
    self.assertEqual(self.written, {LITTLE: CpuSpeedCap.CAP, BIG: CpuSpeedCap.CAP})

  def test_unreadable_hardware_maximum_still_steps_up(self):
    self.hw_max = ""
    self.run_for(20, c4=1.)
    self.assertEqual(self.written[BIG], CpuSpeedCap.RAISED)

  def test_a_failed_write_does_not_reach_hardwared(self):
    self.sudo_write.side_effect = FileNotFoundError
    with mock.patch.object(quiet_cooling, "cloudlog") as log:
      self.run_for(30, c4=1.)
    self.assertEqual(log.exception.call_count, 1)


class TestSelfdrivedCore(unittest.TestCase):
  def test_core_by_device(self):
    for device, core in (("tizi", 6), ("tici", 6), ("mici", 4), ("pc", 4)):
      with self.subTest(device=device), mock.patch.object(quiet_cooling, "HARDWARE") as hw:
        hw.get_device_type.return_value = device
        self.assertEqual(quiet_cooling.selfdrived_core(), core)


class TestFanSteps(unittest.TestCase):
  def setUp(self):
    self.now = 0.
    self.fan = FanSteps(clock=lambda: self.now)

  def run_at(self, temp, seconds=60, ignition=True):
    speeds = []
    for _ in range(round(seconds * 2)):
      self.now += 0.5
      speeds.append(self.fan.update(temp, ignition))
    return speeds

  def test_holds_one_speed_over_a_normal_drive(self):
    self.run_at(74)
    for temp in (76, 72.5, 79, 81, 68, 75):
      self.assertEqual(set(self.run_at(temp)), {50})

  def test_faster_at_once_slower_later(self):
    self.run_at(75)
    self.assertEqual(self.run_at(87, 0.5), [75])
    self.assertEqual(set(self.run_at(75, 20)), {75})
    self.assertEqual(self.run_at(75, 90)[-1], 50)

  def test_full_speed_before_the_comma_overheats(self):
    self.assertEqual(self.run_at(91, 0.5), [100])  # hardwared stops the drive at 96 C and up

  def test_never_slower_when_hotter(self):
    speeds = [FanSteps(clock=lambda: 0.).update(temp, True) for temp in range(110)]
    self.assertEqual(speeds, sorted(speeds))
    self.assertEqual((speeds[0], speeds[-1]), (30, 100))

  def test_ignition_off_limits(self):
    self.run_at(100)
    self.assertEqual(set(self.run_at(100, ignition=False)), {30})
    self.assertEqual(self.run_at(40, 120, ignition=False)[-1], 0)


if __name__ == "__main__":
  unittest.main()
