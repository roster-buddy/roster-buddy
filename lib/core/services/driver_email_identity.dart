import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Shared identity line for roster, leave, union and future email templates.
/// Roster numbers identify a roster line; they must not replace a driver number.
Future<String> driverNumberEmailLine() async {
  final client = Supabase.instance.client;
  final user = client.auth.currentUser;
  if (user == null) return '';
  final profile = await client.from('driver_profiles').select('driver_number')
      .eq('user_id', user.id).maybeSingle();
  final number = (profile?['driver_number'] ?? user.userMetadata?['driver_number'] ?? '').toString().trim();
  return number.isEmpty ? '' : 'Driver Number: $number';
}

/// Manager contact is private account metadata, never a depot-wide default.
String? managerEmailValidator(String? value) {
  final email = value?.trim() ?? '';
  if (email.isEmpty) return null;
  return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)
      ? null : 'Enter a valid manager email address';
}

String currentManagerEmail() =>
    (Supabase.instance.client.auth.currentUser?.userMetadata?['manager_email'] ?? '').toString().trim();

Future<String?> managerEmailForAction(BuildContext context) async {
  final existing = currentManagerEmail();
  if (existing.isNotEmpty && managerEmailValidator(existing) == null) return existing;
  var email = '';
  final form = GlobalKey<FormState>();
  final selected = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Your manager’s email address'),
      content: Form(key: form, child: TextFormField(
        keyboardType: TextInputType.emailAddress,
        decoration: const InputDecoration(labelText: 'Manager email address'),
        onChanged: (value) => email = value,
        validator: (value) => (value ?? '').trim().isEmpty
            ? 'Enter your manager’s email address' : managerEmailValidator(value),
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () {
          if (form.currentState!.validate()) Navigator.pop(context, email.trim());
        }, child: const Text('Save and continue')),
      ],
    ),
  );
  if (selected == null) return null;
  await Supabase.instance.client.auth.updateUser(
      UserAttributes(data: {'manager_email': selected}));
  return selected;
}
