# garrison-shoop/openpilot

A personal fork of [BluePilot](https://github.com/BluePilotDev/bluepilot) (Ford-focused sunnypilot/openpilot)
with a few features of its own, kept on upstream's latest automatically.

You're on the `automation` branch, which holds only the workflows that run the fork. The code is on these branches:

- **`bp-gs`**: what the car runs
- **`bp-gs-preview`**: upstream's latest plus this fork's features, rebuilt and tested within about 10 minutes of any change
- **`bp-dev`**: upstream BluePilot, mirrored
- **`bp-wip`**, **`bp-egpu`**, **`bp-external-storage`**: work in progress and features

Before you change anything, read **[CONTRIBUTING.md](CONTRIBUTING.md)**. It explains how the branches fit together, how to add a feature, how builds reach the car, and the rules for agents.
