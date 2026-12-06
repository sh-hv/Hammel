# Banners (offline, encrypted at build time)

> `Banners/iphone/` and `Banners/ipad/` are empty on purpose: put your images there. With no images the slider is simply hidden.

Banner images live in this repo as plain files. The GitHub workflow encrypts them (AES-GCM) before building the IPA,
so the IPA only contains encrypted copies and a modified banner simply fails to decrypt and is hidden.
No banner is downloaded from the internet.

| | iPhone | iPad |
|---|---|---|
| Folder | `Banners/iphone/` | `Banners/ipad/` |
| File names | `iphone_1.jpg`, `iphone_2.jpg`, `iphone_3.jpg` ... | `ipad_1.jpg`, `ipad_2.jpg`, `ipad_3.jpg` ... |
| Size | **1600 x 900 px** (16:9) | **2400 x 800 px** (3:1) |
| Format | JPG or PNG, sRGB (name them `.jpg`/`.jpeg`/`.png`) | same |
| Weight | under ~400 KB each | under ~600 KB each |

Order = file name order (`1, 2, 3 ... 10` is sorted numerically). Up to 12 banners per set.

## How the app picks the set
The banner measures the **width actually available** (not the screen width):

* width < 600 pt -> iPhone set, height = width x 9/16
* width >= 600 pt -> iPad set, height = width / 3, max width 900 pt, centered

So an iPad in Split View narrower than 600 pt also uses the iPhone set.

## Safe areas
Open `Banners/templates/template_iphone.png` / `template_ipad.png` in your design tool and design on top of them
(then delete the guide layer and export):

* **Safe area**: iPhone 80 px margin on every side; iPad keep content in the middle 70% of the width (left/right 15% may be cropped).
* **Button zone** (bottom-left, ~700 x 170-200 px): leave it empty on the **first** banner, the "Click here / اضغط هنا" button sits there.
* **Page dots**: ~50 px strip at the bottom centre.

## Key
Set a GitHub secret named `BANNER_KEY` (any long random string) to use your own key.
If it is missing, the workflow generates a random key for each build (banners still work).
The key is never stored in the repository.
