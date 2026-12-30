# KASLRProbe

Small iOS app built from the KASLR resolver shipped in Terminus. It downloads the current device's kernelcache, checks that image against the running kernel, and displays the resolved KASLR slide and runtime kernel base.

This target runs the resolver only. It does not call `krw_init` or expose the kernel read/write API.

## Runtime requirements

The upstream Terminus source documents iOS 27.0 through 27.2.1 as the vulnerable range. The disclosure trigger is fixed in iOS 27.3 beta 1. Supported hardware is still determined at runtime; a matching iOS version alone does not guarantee success. The resolver rejects a kernelcache whose identity does not match the running build.

Upstream hardware validation recorded these device/build pairs:

| Device | iOS | Build |
| --- | --- | --- |
| iPad mini (A17 Pro, `iPad16,1`) | 27.2.1 | `24B156` |
| iPhone 11 (`iPhone12,1`) | 27.2.1 | `24B156` |
| iPhone 11 Pro (`iPhone12,3`) | 27.2.1 | `24B156` |
| iPhone 11 Pro Max (`iPhone12,5`) | 27.2.1 | `24B156` |
| iPhone SE (2nd generation, `iPhone12,8`) | 27.0.1 | `24A446` |
| iPhone SE (2nd generation, `iPhone12,8`) | 27.2.1 | `24B156` |
| iPhone 18 Pro (`iPhone19,2`) | 27.0.1 | `24A446` |
| iPhone Duo (`iPhone19,4`) | 27.1 | `24A94425` |

The resolver may return an unsupported-layout, kernelcache, or trigger failure instead of a slide. Keep the app in the foreground while it runs; the attempt can take up to 10 minutes.

## Build

Requires macOS and an Xcode installation with the iOS 27 SDK.

```sh
xcodebuild \
  -project KASLRProbe.xcodeproj \
  -scheme KASLRProbe \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  build
```

To package the unsigned app as an IPA:

```sh
mkdir -p build/Payload
cp -R build/DerivedData/Build/Products/Release-iphoneos/KASLRProbe.app build/Payload/
(cd build && zip -qr ../KASLRProbe-unsigned.ipa Payload)
```

The IPA is unsigned and needs a compatible local install/signing method.

## Provenance and license

The KASLR resolver and related source files come from the supplied Terminus source archive. Terminus is GPL-3.0 with the exceptions stated by its upstream project. Third-party notices and licenses are kept under `third_party/`.
