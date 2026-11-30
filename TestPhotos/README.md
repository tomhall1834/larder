# Test photos

Synthetic fridge, freezer and cupboard photos for trying Scan in the simulator, which has no camera. They are not in the app bundle or any target.

Load them into a simulator's Photos library:

```sh
xcrun simctl addmedia "iPhone Duo (Larder)" TestPhotos/*.jpg
```

They're drawn, not real photos, with printed labels plus one unlabelled tub (fridge) to exercise the "unsure" path. Real photos of your own fridge are a better test of Claude's vision; drop them in here if you want them kept with the project.

To check the confirm screen without an API key, launch a Debug build with the `-LarderScanFixture` argument: scans return a canned reply instead of calling Claude.
