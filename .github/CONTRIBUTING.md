# Contributing to Icefall

Thank you for wanting to contribute! Icefall is a free, open-source macOS app that
runs entirely on your machine with no network, no analytics, and no paid features.

## How to contribute

1. **Report bugs** - Use the bug report template for issues you find
2. **Request features** - Use the feature request template
3. **Submit pull requests** - Follow the steps below

## Developing Icefall

### Prerequisites
- macOS 13.0 or later
- Swift toolchain (via Xcode Command Line Tools)
- No external dependencies are needed

### Building
```sh
cd icefall
bash build.sh
```

### Running
```sh
bash install.sh
```

### Guidelines
- Keep the app 100% free: no payments, licence keys, analytics or network code
- All new features should use only Apple frameworks
- No third-party dependencies unless absolutely necessary
- Test on both Apple silicon and Intel Macs
- Maintain the menu-bar, windowless design

### Releasing
1. Update `CHANGELOG.md` with new changes
2. Update `Info.plist` version if needed
3. Run `bash build.sh` to verify 0 errors
4. Create a GitHub Release (see README for steps)

## Thank you for contributing!
