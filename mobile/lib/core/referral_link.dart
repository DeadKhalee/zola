import '../config.dart';

const referralQueryParameter = 'ref';
final _referralCodePattern = RegExp(r'^[A-Fa-f0-9]{16}$');

String? normalizeReferralCode(Object? value) {
  if (value is! String) return null;
  final code = value.trim();
  return _referralCodePattern.hasMatch(code) ? code.toUpperCase() : null;
}

String? referralCodeFromUri([Uri? source]) {
  final uri = source ?? Uri.base;
  return normalizeReferralCode(uri.queryParameters[referralQueryParameter]);
}

String? referralInviteLink(String code) {
  final normalized = normalizeReferralCode(code);
  if (normalized == null) return null;
  final configured = AppConfig.appBaseUrl.trim();
  final base = configured.isNotEmpty ? Uri.tryParse(configured) : Uri.base;
  if (base == null || (base.scheme != 'http' && base.scheme != 'https') || base.host.isEmpty) return null;
  return base.replace(queryParameters: {referralQueryParameter: normalized}, fragment: '').toString();
}