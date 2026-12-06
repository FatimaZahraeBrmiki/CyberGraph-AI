import 'package:flutter/foundation.dart';

/// App-wide defaults. Everything can be overridden in the Settings screen.
class AppConfig {
  const AppConfig._();

  static const appName = 'CyberGraph AI';
  static const appVersion = '1.0.0';
  static const backendVersionTarget = '1.0.0';

  /// Build with `--dart-define=APP_API_KEY=...` for a development default.
  /// Never ship a real secret inside a production build.
  static const compileTimeApiKey = String.fromEnvironment('APP_API_KEY');

  static const compileTimeBaseUrl = String.fromEnvironment('BACKEND_URL');

  static String get defaultBaseUrl {
    if (compileTimeBaseUrl.isNotEmpty) return compileTimeBaseUrl;
    if (kIsWeb) return 'http://localhost:8000';
    if (defaultTargetPlatform == TargetPlatform.android) {
      // Android emulator loopback alias for the host machine.
      return 'http://10.0.2.2:8000';
    }
    return 'http://localhost:8000';
  }

  static String get defaultApiKey => compileTimeApiKey;

  static const nodeTypeOrder = <String>[
    'CVE',
    'CWE',
    'CAPEC',
    'Technique',
    'Mitigation',
    'Group',
    'Package',
  ];

  static const suggestedQuestions = <String>[
    'What is CVE-2021-44228?',
    'Is CVE-2021-44228 known to be exploited?',
    'What is CWE-79?',
    'Which attack patterns exploit CWE-502?',
    'What mitigations exist for T1190?',
    'Which techniques are related to this vulnerability?',
    'What is the path between CVE-2021-44228 and CWE-502?',
    'Which CVEs have an EPSS score above 0.9?',
    'Which techniques have the most mitigations?',
    'Which threat groups use technique T1190?',
    'Which packages are affected by CVE-2021-44228?',
    'Summarise the weaknesses behind the Log4Shell vulnerability.',
  ];

  static const officialSources = <({String name, String url, String note})>[
    (name: 'NVD (NIST)', url: 'https://nvd.nist.gov/', note: 'CVE records, CVSS and CWE mappings'),
    (name: 'MITRE CWE', url: 'https://cwe.mitre.org/', note: 'Weakness definitions and CAPEC links'),
    (name: 'MITRE CAPEC', url: 'https://capec.mitre.org/', note: 'Attack patterns and ATT&CK mappings'),
    (name: 'MITRE ATT&CK', url: 'https://attack.mitre.org/', note: 'Techniques, mitigations and groups'),
    (name: 'CISA KEV', url: 'https://www.cisa.gov/known-exploited-vulnerabilities-catalog', note: 'Known exploited vulnerabilities'),
    (name: 'FIRST EPSS', url: 'https://www.first.org/epss/', note: 'Exploit prediction scores'),
    (name: 'OSV', url: 'https://osv.dev/', note: 'Open source package vulnerabilities'),
  ];

  static const localHistoryDisclosure =
      'Chat history is stored only on this device. The backend does not persist '
      'transcripts: it uses the conversation ID supplied with each request.';
}
