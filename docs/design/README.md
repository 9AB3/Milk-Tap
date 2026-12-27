# Milk Tap artwork

<img src="../../ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Winking cream milk drop with coral cheeks on butter yellow" width="160">

Use the [opaque 1024 × 1024 icon](../../ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png) for the app. iOS applies the corner mask. The previous leaf design is archived as LegacyLeafIcon.svg.

The [shared image set](../../ios/Shared/Brand.xcassets/MilkMascot.imageset) holds the same art at 288 × 288 for the app and widget extension. Use MilkDrop for decorative artwork. Timing, side and pause status always have visible text.

[MilkBrand.swift](../../ios/Shared/MilkBrand.swift) defines the adaptive palette. Purple identifies left, berry identifies right, and coral is decorative. The feed summary uses butter yellow by day and plum by night. A blush panel and a text label distinguish a paused feed.

When reviewing the app, check empty history, a multi-hour interval, a running and paused feed, and both appearances. At text sizes above Large, the mascot gives up its space in the summary. Check the large widget in full colour and tinted mode and confirm that hiding feed details still hides the chart.
