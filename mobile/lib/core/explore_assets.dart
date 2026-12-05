/// Local Explore artwork lives in `mobile/assets/images/explore/`.
///
/// Add a picture to that folder, then map its campaign ID to the asset path:
/// `'<campaign-id>': 'assets/images/explore/your-picture.jpg'`.
/// The map starts empty so no missing placeholder images are bundled.
class ExploreAssets {
  ExploreAssets._();

  static const Map<String, String> campaignImages = {
    // 'campaign-id-from-admin': 'assets/images/explore/product-feedback.jpg',
    // 'another-campaign-id': 'assets/images/explore/community-study.png',
  };

  static String? forCampaign(Map<String, dynamic> campaign) {
    final id = campaign['campaign_id']?.toString();
    if (id == null || id.isEmpty) return null;
    return campaignImages[id];
  }
}