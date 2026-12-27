"""The comma 3X's fixed fan speeds (fan_steps.py)."""
import unittest
from unittest import mock

from openpilot.bluepilot.system.hardware import fan_steps
from openpilot.bluepilot.system.hardware.fan_steps import FanSteps


class TestSupported(unittest.TestCase):
  def test_only_the_comma_3x(self):
    for device, supported in (("tizi", True), ("tici", True), ("mici", False), ("pc", False)):
      with self.subTest(device=device), mock.patch.object(fan_steps, "HARDWARE") as hw:
        hw.get_device_type.return_value = device
        self.assertEqual(fan_steps.supported(), supported)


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
    for temp in (76, 72.5, 76.9, 71, 65, 75):
      self.assertEqual(set(self.run_at(temp)), {50})

  def test_faster_at_once_slower_later(self):
    self.run_at(75)
    self.assertEqual(self.run_at(78, 0.5), [75])
    self.assertEqual(set(self.run_at(70, 20)), {75})
    self.assertEqual(self.run_at(70, 90)[-1], 50)

  def test_full_speed_well_before_the_comma_overheats(self):
    self.assertEqual(self.run_at(83, 0.5), [100])  # hardwared stops the drive above 96 C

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
