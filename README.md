# Color Clamper

Color Clamper is an Aseprite extension that reduces the number of colors in
the active sprite.

The extension:

1. Finds every visible RGB color in the image layers and counts its pixels.
2. Groups colors with weighted k-means using either RGB or OKLab distance.
3. Replaces each color with the centroid of its group.

Alpha values are preserved, and fully transparent pixels are not changed.

## Installing

1. Download or clone this repository.
2. In Aseprite, open **Edit > Preferences > Extensions**.
3. Click **Add Extension**, select this repository as a ZIP file, and enable it.
4. Run **Edit > Color Clamper > Clamp Colors...**.

To create a ZIP for installation, select `main.lua`, `package.json`, and
`README.md` and compress them while keeping those files at the ZIP root.

## Usage

Choose the number of color groups and a color space in the dialog. RGB is
useful for matching raw channel values; OKLab generally produces more
perceptually balanced groups. Frequent colors have more influence on the
centroids than rare colors. A smaller number produces stronger color
reduction. The operation is undoable with Aseprite's normal Undo command.
