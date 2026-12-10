import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:http/http.dart' as http;

import 'professional_history.dart';

const professionalBuild = bool.fromEnvironment('MYDESK_PROFESSIONAL');
const _apiKey = String.fromEnvironment('MYDESK_FIREBASE_API_KEY');

class ProfessionalAccount extends StatefulWidget {
  const ProfessionalAccount({super.key, required this.workspace});

  final Widget workspace;

  @override
  State<ProfessionalAccount> createState() => _ProfessionalAccountState();
}

class _ProfessionalAccountState extends State<ProfessionalAccount> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _client = http.Client();
  String? _token;
  String? _refreshToken;
  DateTime? _tokenExpires;
  String? _message;
  Map<String, dynamic>? _account;
  final _users = <Map<String, dynamic>>[];
  String? _next;
  bool _licensed = false;
  bool _admin = false;
  bool _busy = false;
  Timer? _licenseTimer;

  @override
  void initState() {
    super.initState();
    _licenseTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (_licensed && !_busy && mounted) {
        unawaited(_run(() => _check(claim: false)));
      }
    });
  }

  @override
  void dispose() {
    _licenseTimer?.cancel();
    RustDeskMultiWindowManager.instance.professionalSessionAllowed = false;
    _email.dispose();
    _password.dispose();
    _client.close();
    super.dispose();
  }

  Future<Map<String, dynamic>> _post(Uri uri, Map<String, dynamic> data,
      {String? token}) async {
    final response = await _client
        .post(uri,
            headers: {
              'Content-Type': 'application/json',
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode(data))
        .timeout(const Duration(seconds: 15));
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      final error = json['error'];
      throw StateError(error is Map && error['message'] is String
          ? error['message'] as String
          : 'Request failed');
    }
    return json;
  }

  Future<Map<String, dynamic>> _auth(String name, Map<String, dynamic> data) {
    if (_apiKey.isEmpty) throw StateError('Firebase configuration is missing.');
    return _post(
      Uri.https('identitytoolkit.googleapis.com', '/v1/accounts:$name',
          {'key': _apiKey}),
      data,
    );
  }

  Future<Map<String, dynamic>> _call(
      String name, Map<String, dynamic> data) async {
    await _refreshIfNeeded();
    final response = await _post(
      Uri.https('us-central1-mydesk-remote.cloudfunctions.net', '/$name'),
      {'data': data},
      token: _token,
    );
    return response['result'] as Map<String, dynamic>;
  }

  Future<void> _refreshIfNeeded() async {
    if (_tokenExpires?.isAfter(DateTime.now()) == true) return;
    final refreshToken = _refreshToken;
    if (refreshToken == null) throw StateError('Sign in again.');
    final response = await _client.post(
      Uri.https('securetoken.googleapis.com', '/v1/token', {'key': _apiKey}),
      body: {'grant_type': 'refresh_token', 'refresh_token': refreshToken},
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw StateError('Sign in again.');
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    _token = result['id_token'] as String;
    _refreshToken = result['refresh_token'] as String;
    _setTokenExpiry(result['expires_in'] as String);
  }

  void _setTokenExpiry(String expiresIn) {
    _tokenExpires =
        DateTime.now().add(Duration(seconds: int.parse(expiresIn) - 60));
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _message = null;
      _busy = true;
    });
    try {
      await action();
    } on StateError catch (error) {
      _message = error.message;
    } on Exception {
      _message = 'Unable to complete the request. Please try again.';
    } finally {
      if (mounted) {
        final manager = RustDeskMultiWindowManager.instance;
        final wasLicensed = manager.professionalSessionAllowed;
        manager.professionalSessionAllowed = _licensed;
        if (wasLicensed && !_licensed) {
          unawaited(manager.closeAllSubWindows());
        }
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _signIn({required bool register}) async {
    final result = await _auth(register ? 'signUp' : 'signInWithPassword', {
      'email': _email.text.trim(),
      'password': _password.text,
      'returnSecureToken': true,
    });
    if (!mounted) return;
    _password.clear();
    final token = result['idToken'] as String;
    final claims = jsonDecode(utf8
            .decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))))
        as Map<String, dynamic>;
    if (claims['email_verified'] != true) {
      if (register) {
        await _auth(
            'sendOobCode', {'requestType': 'VERIFY_EMAIL', 'idToken': token});
      }
      _message = register
          ? 'Check your email for a verification link, then sign in.'
          : 'Verify your email address before signing in.';
      return;
    }
    _token = token;
    _refreshToken = result['refreshToken'] as String;
    _setTokenExpiry(result['expiresIn'] as String);
    _admin = claims['mydeskAdmin'] == true;
    if (_admin) {
      _account = await _call('registerAccount', {});
      await _loadUsers();
    } else {
      await _check();
    }
  }

  Future<void> _check({bool claim = true}) async {
    if (claim) _licensed = false;
    try {
      await _validateDevice(claim);
    } catch (_) {
      _licensed = false;
      rethrow;
    }
  }

  Future<void> _validateDevice(bool claim) async {
    _account = await _call('registerAccount', {});
    if (!mounted || _account?['status'] != 'approved') {
      _licensed = false;
      return;
    }
    const key = 'mydesk-professional-device-token';
    var token = bind.getLocalFlutterOption(k: key);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(token)) {
      if (!claim) throw StateError('Register this device again.');
      final random = Random.secure();
      token = List.generate(
              32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();
      await bind.setLocalFlutterOption(k: key, v: token);
      if (bind.getLocalFlutterOption(k: key) != token) {
        throw StateError('Unable to save this installation’s device token.');
      }
    }
    _account =
        await _call('checkDevice', {'deviceToken': token, 'claim': claim});
    _licensed = true;
  }

  Future<void> _loadUsers({bool more = false}) async {
    final result = await _call('listAccounts', {if (more) 'after': _next});
    if (!more) _users.clear();
    _users.addAll((result['accounts'] as List).cast<Map<String, dynamic>>());
    _next = result['next'] as String?;
  }

  String _expiry(Map<String, dynamic> account) {
    final expiry = account['subscriptionUntil'] as int;
    return expiry == 0
        ? 'No subscription'
        : 'Expires ${DateTime.fromMillisecondsSinceEpoch(expiry, isUtc: true).toIso8601String().split('T').first} UTC';
  }

  Future<void> _manage(Map<String, dynamic> user, String action) async {
    final data = <String, dynamic>{'uid': user['uid'], 'action': action};
    if (action == 'setSubscription') {
      final today = DateTime.now();
      final date = await showDatePicker(
        context: context,
        initialDate: today.add(const Duration(days: 30)),
        firstDate: today,
        lastDate: DateTime(today.year + 10, today.month, today.day),
        helpText: 'Select the subscription expiration date (UTC midnight)',
      );
      if (date == null || !mounted) return;
      data['subscriptionUntil'] =
          DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch;
    }
    await _run(() async {
      await _call('manageAccount', data);
      await _loadUsers();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: ListTile(
            leading: const Icon(Icons.desktop_windows_outlined),
            title: const Text('MyDesk Professional'),
            subtitle: _account == null
                ? null
                : Text('${_account!['status']} · ${_expiry(_account!)}'),
            trailing: _token == null
                ? null
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    if (_licensed)
                      IconButton(
                        tooltip: 'Connection history',
                        onPressed: () => showProfessionalHistory(context),
                        icon: const Icon(Icons.history),
                      ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                                _token = null;
                                _refreshToken = null;
                                _tokenExpires = null;
                                _account = null;
                                _licensed = false;
                                _admin = false;
                                _users.clear();
                                _next = null;
                                _message = null;
                              }),
                      child: const Text('Sign out'),
                    ),
                  ]),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(_message!,
                style:
                    TextStyle(color: Theme.of(context).colorScheme.onSurface)),
          ),
        Expanded(
          child: _licensed && !_admin
              ? widget.workspace
              : ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    if (_token == null) ...[
                      TextField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          decoration:
                              const InputDecoration(labelText: 'Email')),
                      TextField(
                          controller: _password,
                          obscureText: true,
                          decoration:
                              const InputDecoration(labelText: 'Password')),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => _signIn(register: false)),
                        child: const Text('Sign in'),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => _signIn(register: true)),
                        child: const Text('Create account'),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                  await _auth('sendOobCode', {
                                    'requestType': 'PASSWORD_RESET',
                                    'email': _email.text.trim(),
                                  });
                                  _message =
                                      'Check your email for a reset link.';
                                }),
                        child: const Text('Reset password'),
                      ),
                    ] else ...[
                      if (_admin) ...[
                        FilledButton(
                          onPressed:
                              _busy ? null : () => _run(() => _loadUsers()),
                          child: const Text('Refresh accounts'),
                        ),
                        for (final user in _users)
                          ListTile(
                            title: Text(user['email'] as String),
                            subtitle:
                                Text('${user['status']} · ${_expiry(user)}'),
                            trailing: PopupMenuButton<String>(
                              enabled: !_busy,
                              onSelected: (action) => _manage(user, action),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                    value: 'approve', child: Text('Approve')),
                                PopupMenuItem(
                                    value: 'suspend', child: Text('Suspend')),
                                PopupMenuItem(
                                    value: 'revoke', child: Text('Revoke')),
                                PopupMenuItem(
                                    value: 'resetDevice',
                                    child: Text('Reset device')),
                                PopupMenuItem(
                                    value: 'setSubscription',
                                    child: Text('Set subscription expiry')),
                              ],
                            ),
                          ),
                        if (_next != null)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _run(() => _loadUsers(more: true)),
                            child: const Text('More accounts'),
                          ),
                      ] else
                        FilledButton(
                          onPressed: _busy ? null : () => _run(_check),
                          child: const Text('Check account status'),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
