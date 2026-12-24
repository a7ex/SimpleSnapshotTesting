## Review one image pair at a time

Run `python3 compareImageFolders.py` to start the local server and open
Safari on macOS. Choose two folders. For each folder, you can specify a
filename prefix and suffix to ignore. For example, ignoring `Snapshot_` and
`.1` makes `Snapshot_Name.1.png` match `name.png`. Matching ignores case and
subfolders. Duplicate names within a folder stop the comparison.

Choose ImageMagick, DSSIM, PerceptualDiff, or Apple Vision, enter a threshold, and click
**Start comparison**. The review includes pairs with a positive score at or
above the threshold and pairs with different pixel dimensions. Unmatched
images are counted but not shown.

**Apple Vision** runs locally on macOS using `xcrun swift` and the included
`VisionDistances.swift` helper. It requires macOS 14 or later and the Xcode
command line tools. It compares revision 2 feature prints using Scale Fit.
The default threshold of `0.01` is a distance, not a percentage. Lower it to
review smaller differences. Vision can miss subtle changes, so check the
threshold against examples from your own images.

Press **Space** to toggle the left image between the two versions. Press
**1** for a false positive, **2** for an actual change, or **3** if unsure.
Each choice advances to the next unreviewed pair. Use **←** and **→** to
navigate between pairs.

After reviewing the last pair, choose **View results → List file paths**.
Filter by classification and folder, then click **Copy paths**. Copy the
paths before reloading or closing the page, as classifications are not
saved. Reviewing images does not modify the originals.

Closing the last review tab or navigating away normally stops the server
after three seconds. Refreshing the page or switching tabs keeps it running.
**Quit** stops the server for all tabs and asks the browser to close the
current tab. If Safari blocks this, close the tab manually. If the browser
quits without notifying the server, press **Ctrl+C** in the terminal.

## List view and image replacement

Run `python3 compare.py` to access the list view, replace selected images,
or review one pair at a time.

## Requirements
 - `python3` - contained in standard macOS
 - ImageMagick - install with `brew install imagemagick` [https://imagemagick.org](https://imagemagick.org)
 - DSSIM - install with `brew install dssim` [https://kornel.ski/dssim](https://kornel.ski/dssim) (only if 'dssim' is selected for image comparison)
 - PerceptualDiff - install with `brew install perceptualdiff` [https://pdiff.sourceforge.net/](https://pdiff.sourceforge.net/) (only if 'perceptualdiff' is selected for image comparison)
 - `xcrun` - contained in 'Xcode' (only if 'Vision' is selected for image comparison)
 
