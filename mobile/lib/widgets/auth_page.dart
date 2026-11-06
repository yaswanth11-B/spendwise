import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_client.dart';
import '../services/api_config.dart';
import '../services/spendwise_api.dart';

const _authNavy = Color(0xFF08131F);
const _authPanel = Color(0xFF101E2B);
const _authMuted = Color(0xFF8FA1B2);
const _authEmerald = Color(0xFF57D6A0);

class AuthPage extends StatefulWidget {
  const AuthPage({
    required this.api,
    required this.onSignedIn,
    required this.onContinueLocally,
    super.key,
  });

  final SpendWiseApi api;
  final Future<void> Function() onSignedIn;
  final Future<void> Function() onContinueLocally;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _registering = false;
  bool _working = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _working = true;
      _error = null;
      _notice = null;
    });
    try {
      if (_registering) {
        await widget.api.register(_name.text, _email.text, _password.text);
        if (!mounted) return;
        setState(() {
          _registering = false;
          _notice =
              'If registration can be completed, sign in with your credentials.';
          _password.clear();
        });
      } else {
        await widget.api.signIn(_email.text, _password.text);
        await widget.onSignedIn();
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.statusCode == 401
            ? 'Email or password is incorrect. Please try again.'
            : 'Could not complete the request. Check your connection and try again.';
      });
    } on SocketException {
      if (!mounted) return;
      setState(() {
        _error =
            'Could not reach SpendWise. Check the API URL and your connection.';
      });
    } on TimeoutException {
      if (!mounted) return;
      setState(() => _error = 'The request timed out. Please try again.');
    } on HttpException {
      if (!mounted) return;
      setState(() => _error =
          'Could not reach SpendWise. Check the API URL and your connection.');
    } on ApiConfigurationException {
      if (!mounted) return;
      setState(() {
        _error =
            'Cloud sign-in is not configured. Set SPENDWISE_API_BASE_URL for this build.';
      });
    } on FormatException {
      if (!mounted) return;
      setState(() => _error = 'The server returned an invalid response.');
    } on StateError {
      if (!mounted) return;
      setState(
          () => _error = 'Your session could not be restored. Sign in again.');
    } on PlatformException {
      if (!mounted) return;
      setState(() {
        _error = 'Secure storage is unavailable on this device.';
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _authNavy,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Card(
                color: _authPanel,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(
                          Icons.account_balance_wallet_rounded,
                          color: _authEmerald,
                          size: 38,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _registering ? 'Create your account' : 'Welcome back',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Sign in for cloud backup, cross-device sync, account recovery, and cloud transaction history. Your local account remains available without signing in.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _authMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 22),
                        if (_registering) ...[
                          TextFormField(
                            controller: _name,
                            textCapitalization: TextCapitalization.words,
                            decoration:
                                const InputDecoration(labelText: 'Name'),
                            validator: (value) =>
                                (value?.trim().length ?? 0) < 2
                                    ? 'Enter your name'
                                    : null,
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(labelText: 'Email'),
                          validator: (value) => value != null &&
                                  RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                                      .hasMatch(value.trim())
                              ? null
                              : 'Enter a valid email address',
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _password,
                          obscureText: true,
                          autofillHints: [
                            _registering
                                ? AutofillHints.newPassword
                                : AutofillHints.password,
                          ],
                          decoration:
                              const InputDecoration(labelText: 'Password'),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return 'Enter your password';
                            }
                            if (_registering &&
                                (value.length < 12 ||
                                    !RegExp(r'[a-z]').hasMatch(value) ||
                                    !RegExp(r'[A-Z]').hasMatch(value) ||
                                    !RegExp(r'[0-9]').hasMatch(value))) {
                              return 'Use 12+ characters with upper, lower, and numeric characters';
                            }
                            return null;
                          },
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 14),
                          Text(
                            _error!,
                            style: const TextStyle(color: Color(0xFFFF9B87)),
                          ),
                        ],
                        if (_notice != null) ...[
                          const SizedBox(height: 14),
                          Text(
                            _notice!,
                            style: const TextStyle(color: _authEmerald),
                          ),
                        ],
                        const SizedBox(height: 18),
                        FilledButton(
                          onPressed: _working ? null : _submit,
                          child: _working
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Text(
                                  _registering ? 'Create account' : 'Sign in'),
                        ),
                        TextButton(
                          onPressed: _working
                              ? null
                              : () => setState(() {
                                    _registering = !_registering;
                                    _error = null;
                                    _notice = null;
                                  }),
                          child: Text(
                            _registering
                                ? 'Already have an account? Sign in'
                                : 'New to SpendWise? Create an account',
                          ),
                        ),
                        TextButton(
                          onPressed: _working ? null : widget.onContinueLocally,
                          child: const Text('Continue using SpendWise locally'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
