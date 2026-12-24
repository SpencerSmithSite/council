import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backend.dart';
import 'inference_backend.dart';

/// Asking the reader, once per service, before a question is sent to an AI
/// run by someone else. The Apple app's `CloudConsent` does the same.
///
/// The amber line under the choice in AI Backend says where questions go, but
/// it can be dismissed and asks nothing. Apple's App Review (Guideline
/// 5.1.2(i), November 2025) wants the third-party AI named and the person's
/// permission given before their data is sent; Google Play's prominent
/// disclosure rule asks much the same. So the first question to each service
/// waits for a yes.
///
/// Only the cloud backend asks. A downloaded model and Ollama are the
/// device's or the reader's own; so is a Custom service on this machine or
/// the reader's own network ([isOwnNetworkAddress]). A Custom service
/// anywhere else asks, named by its host.
///
/// The answers are lines of one string under [cloudConsentKey]. Reset All
/// Settings leaves them, as it leaves the AI configuration they belong to;
/// choosing another backend is how a reader stops sending.
const String cloudConsentKey = 'ai_sharing_allowed';

class CloudConsentRequest {
  /// What the reader knows it as: "Claude", or a custom host.
  final String service;

  /// Who receives the data: "Anthropic", or the custom host again.
  final String company;

  /// Remembers the answer for this service only.
  final String key;

  const CloudConsentRequest({
    required this.service,
    required this.company,
    required this.key,
  });

  /// Whether the service is one the reader set up themselves, named by its
  /// host, rather than a provider with a company behind it.
  bool get isCustom => service == company;

  @override
  bool operator ==(Object other) =>
      other is CloudConsentRequest &&
      other.service == service &&
      other.company == company &&
      other.key == key;

  @override
  int get hashCode => Object.hash(service, company, key);

  /// The question, naming the service.
  String get title => 'Send your questions to $service?';

  /// Who receives what, and on whose account: the company, not only the
  /// product.
  String get message {
    const change =
        'You can choose another way to answer in Settings, under AI Backend.';
    if (isCustom) {
      return 'Each question you ask, with the passages Council finds for it, '
          'will be sent to $company, the service you set up, so it can write '
          'the answer. Its own privacy policy covers what it receives. '
          'Council collects nothing itself.\n\n$change';
    }
    return 'Each question you ask, with the passages Council finds for it, '
        'will be sent to $company, the maker of $service, on your API key, so '
        "it can write the answer. $company's privacy policy covers what it "
        'receives. Council collects nothing itself.\n\n$change';
  }
}

/// The same question about a service that reads aloud. Asked apart from the
/// one about answers, even where one key serves both, because what is sent is
/// something else.
class VoiceConsentRequest extends CloudConsentRequest {
  const VoiceConsentRequest(
      {required super.service, required super.company, required super.key});

  @override
  String get title => 'Send what you listen to to $service?';

  @override
  String get message {
    final who = isCustom ? company : '$company, the maker of $service';
    return 'The text being read aloud will be sent to $who, on your API key, '
        "so it can be spoken. $company's privacy policy covers what it "
        'receives. Council collects nothing itself.\n\n'
        'You can choose another voice in Settings, under Read aloud.';
  }
}

/// The service [backend] sends questions to, when it needs asking about.
CloudConsentRequest? cloudConsentRequestFor(InferenceBackend backend) {
  if (backend is! CloudBackend) return null;
  if (backend.provider == CloudProvider.custom) {
    if (isOwnNetworkAddress(backend.baseUrl)) return null;
    final host = backend.host;
    final name = host.isEmpty ? 'the service you set up' : host;
    return CloudConsentRequest(
      service: name,
      company: name,
      key: 'server:${host.toLowerCase()}',
    );
  }
  return CloudConsentRequest(
    service: backend.provider.label,
    company: cloudProviderCompany(backend.provider),
    key: 'cloud:${backend.provider.id}',
  );
}

/// The company behind each built-in provider, which is who the data goes to
/// and whose privacy policy applies.
String cloudProviderCompany(CloudProvider provider) => switch (provider) {
      CloudProvider.anthropic => 'Anthropic',
      CloudProvider.openai => 'OpenAI',
      CloudProvider.gemini => 'Google',
      CloudProvider.xai => 'xAI',
      CloudProvider.custom => provider.label,
    };

List<String> _allowed(SharedPreferences prefs) =>
    (prefs.getString(cloudConsentKey) ?? '')
        .split('\n')
        .where((line) => line.isNotEmpty)
        .toList();

Future<bool> isCloudConsentGiven(CloudConsentRequest request) async {
  final prefs = await SharedPreferences.getInstance();
  return _allowed(prefs).contains(request.key);
}

Future<void> giveCloudConsent(CloudConsentRequest request) async {
  final prefs = await SharedPreferences.getInstance();
  final allowed = _allowed(prefs);
  if (allowed.contains(request.key)) return;
  await prefs.setString(cloudConsentKey, [...allowed, request.key].join('\n'));
}

/// Whether a custom service's [address] is on this machine or the reader's
/// own network (a private or link-local address, or a .local name), where
/// questions never leave their hands, so neither the off-device card nor
/// the consent question is shown. The Apple app's
/// `BackendChoice.Privacy.server` draws the same line.
bool isOwnNetworkAddress(String address) {
  final trimmed = address.trim();
  final uri =
      Uri.tryParse(trimmed.contains('://') ? trimmed : 'http://$trimmed');
  final host = (uri?.host ?? '').toLowerCase();
  if (host.isEmpty) return false;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host == '::1' ||
      host.endsWith('.local') ||
      host.endsWith('.lan') ||
      host.endsWith('.home.arpa')) {
    return true;
  }
  if (host.contains(':')) {
    // IPv6: link-local fe80::/10 and unique local fc00::/7.
    return RegExp(r'^(fe[89ab]|f[cd])').hasMatch(host);
  }
  final parts = host.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((p) => p == null || p < 0 || p > 255)) {
    return false;
  }
  final a = parts[0]!, b = parts[1]!;
  return a == 127 ||
      a == 10 ||
      (a == 192 && b == 168) ||
      (a == 169 && b == 254) ||
      (a == 172 && b >= 16 && b <= 31);
}
