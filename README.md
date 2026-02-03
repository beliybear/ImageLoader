# ImageLoader

Load and cache images by URL. Memory + optional disk cache, no dependencies.

## Requirements

- iOS 15.0+ / macOS 12.0+
- Swift 5.9+
- Xcode 15.0+
- UIKit (iOS) / AppKit (macOS)

## Installation

### Swift Package Manager

```swift
dependencies: [
    .package(url: "https://github.com/beliybear/ImageLoader.git", from: "1.0.0")
]
```

## Usage

```swift
import ImageLoader

// Load image
let image = await ImageLoader.image(for: url)

// Set on view (UIImageView / NSImageView)
imageView.setImage(from: url)

// SwiftUI
AsyncImageView(url: url)
```

## Credits

- [beliybear](https://socprofile.com/beliy.bear/) (Ian Belyakov)

## License

MIT
