Put Explore card pictures in this folder (JPG, PNG, or WebP).

Then open `mobile/lib/core/explore_assets.dart` and add a map entry that connects
the campaign ID shown in the admin portal to the exact file path, for example:

```dart
'campaign-id-from-admin': 'assets/images/explore/product-feedback.jpg',
```

The path is relative to the `mobile` folder. Keep image files directly inside
this folder so Flutter includes them in the app.