import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local presentation preferences; never used for eligibility or balances.
class AppPreferences extends ChangeNotifier {
  AppPreferences._();
  static final AppPreferences instance = AppPreferences._();

  SharedPreferences? _store;
  String language = 'en';
  double textScale = 1;
  bool highContrast = false;
  bool get isChichewa => language == 'ny';
  String text(String english, String chichewa) => isChichewa ? chichewa : english;

  Future<void> load() async {
    _store = await SharedPreferences.getInstance();
    language = _store!.getString('zola_language') ?? 'en';
    textScale = _store!.getDouble('zola_text_scale') ?? 1;
    highContrast = _store!.getBool('zola_high_contrast') ?? false;
  }

  Future<void> setLanguage(String value) async {
    language = value == 'ny' ? 'ny' : 'en';
    await _store?.setString('zola_language', language);
    notifyListeners();
  }

  Future<void> setTextScale(double value) async {
    textScale = value.clamp(.9, 1.35).toDouble();
    await _store?.setDouble('zola_text_scale', textScale);
    notifyListeners();
  }

  Future<void> setHighContrast(bool value) async {
    highContrast = value;
    await _store?.setBool('zola_high_contrast', value);
    notifyListeners();
  }
}
