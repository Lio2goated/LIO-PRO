ARCHIVE - DO NOT SERVE, DO NOT DEPLOY, DO NOT GIVE TO CUSTOMERS
=====================================================================
These are the download packages that were on the void-rebuild test branch on 5 Dec 2026 (copied from the
store-test branch). Every Windows package here contains code that can CHANGE THE MONITOR REFRESH RATE
(SetFrequency / ChangeDisplaySettings), which Lio Tweaks / Void Gaming Tweaks must never do.

They were removed from every download-serving location on void-rebuild (netlify/lib/downloads-data.mjs and
packs-src/dist) and kept here only as a record. This folder is outside public/ and netlify/, so it is not
published and not bundled into the server functions. The files have an extra ".unsafe" ending on purpose.

They were never on the live site: production (main / the 10 Nov deploy) serves different, older packages
that contain no display-changing code, and production was not changed.

Replacement packages will be rebuilt by tools/build_packs.py from the reviewed engine (commit 97c67f0)
after the Void rebrand and testing, and scanned with packs-src/tests/void/scan_downloads.py.

SHA-256 of each archived file (identical to the original it was copied from):
33e286076a11dee583d0987f540a751be051261ba29e783d7ca564f17fb99619  Lio-FPS-Boost-Setup.exe.unsafe  (was packs-src/dist/Lio-FPS-Boost-Setup.exe)
9deaddf6e35ac50a5cdd2ed1e24df7c118c7ab98505f126741e989ebf06639ab  Lio-FPS-Boost.zip.unsafe  (was packs-src/dist/Lio-FPS-Boost.zip)
677d6a352a749c2b9d2b5e1e05f8b4d1a62f6bbba36285facf26a7023839bbcc  Lio-Ping-Reducer-Setup.exe.unsafe  (was packs-src/dist/Lio-Ping-Reducer-Setup.exe)
189cbf4dd2e752e37819f3512d019c83709b7b877ac2fd3d158e136572adc173  Lio-Ping-Reducer.zip.unsafe  (was packs-src/dist/Lio-Ping-Reducer.zip)
ea95af826b4abd89d8d4517a8b4c1e529d61c3aeb787c6255572ab8ea574fc04  Lio-Tweaks-Input-Delay-Pack-Setup.exe.unsafe  (was packs-src/dist/Lio-Tweaks-Input-Delay-Pack-Setup.exe)
a14c9999c1bfa4e0ee46c4c0e31b21d9c19844f46440cf9dea5af87a4cf5feb3  Lio-Tweaks-Input-Delay-Pack.zip.unsafe  (was packs-src/dist/Lio-Tweaks-Input-Delay-Pack.zip)
aaa2d39baa8859c843d7b3c3f4148371e48c0c0bbc0f0d7871d76b5ca0e77483  Lio-Ultimate-Tweaks-Setup.exe.unsafe  (was packs-src/dist/Lio-Ultimate-Tweaks-Setup.exe)
929b421d09112b1c7d411dd47b1a28dd1ca296e355610790783db79104215df4  Lio-Ultimate-Tweaks.zip.unsafe  (was packs-src/dist/Lio-Ultimate-Tweaks.zip)
79e67b2fd4588f9af85a31eb26a70df48426a6095744a87e4d2c2fde578cb578  downloads-data.mjs.unsafe.txt  (was netlify/lib/downloads-data.mjs)
849d4acdd8ad8255177838eaad73af4d0ad712120c3738d57aa49bdf62498a54  installers-src.json.unsafe  (was packs-src/dist/installers-src.json)
012dd951e0132e13f61e0fb1debef6ac8818bf350fb80d388523aaf6a5825cec  release.json.unsafe.txt  (was public/download/release.json)
