import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/guardian_invite.dart';
import '../models/trusted_contact.dart';
import '../providers/contacts_provider.dart';
import '../services/api_client.dart';
import '../services/guardian_service.dart';
import '../theme/home_theme.dart';
import '../widgets/pin.dart';
import '../widgets/ui.dart';

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  List<GuardianRelationshipSummary> _guardians = [];
  bool _loadingGuardians = true;
  bool _guardiansFailed = false;

  @override
  void initState() {
    super.initState();
    _loadGuardians();
  }

  Future<void> _loadGuardians() async {
    try {
      final relationships = await guardianService.fetchMyRelationships();
      if (!mounted) return;
      setState(() {
        _guardians = relationships;
        _loadingGuardians = false;
        _guardiansFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingGuardians = false;
        _guardiansFailed = true;
      });
    }
  }

  Future<void> _addContact() => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const _AddContactScreen()),
      );

  Future<void> _inviteGuardian() async {
    final alreadyConnected = await Navigator.of(context).push(
      MaterialPageRoute<bool>(builder: (_) => const _InviteGuardianScreen()),
    );
    if (alreadyConnected == null) return;
    if (alreadyConnected && mounted) showMessage(context, 'They are already your guardian.');
    await _loadGuardians();
  }

  Future<void> _removeContact(TrustedContact contact) async {
    final provider = context.read<ContactsProvider>();
    final confirmed = await confirmWithPin(
      context,
      title: 'Remove ${contact.name}?',
      message: 'They will no longer be messaged when you start an SOS.',
      confirmLabel: 'Remove',
      confirmColor: HomeColors.sosCrimson,
    );
    if (confirmed) await provider.removeContact(contact.id);
  }

  Future<void> _removeGuardian(GuardianRelationshipSummary guardian) async {
    final confirmed = await confirmWithPin(
      context,
      title: 'Remove ${guardian.name}?',
      message: "They will no longer see your SOS or your location. The app won't tell them.",
      confirmLabel: 'Remove',
      confirmColor: HomeColors.sosCrimson,
    );
    if (!confirmed) return;
    try {
      await guardianService.removeGuardian(guardian.relationshipId);
    } on ApiException catch (e) {
      // 404: already gone, which is what she wanted.
      if (e.statusCode != 404) return _notRemoved(guardian);
    } catch (_) {
      return _notRemoved(guardian);
    }
    if (!mounted) return;
    setState(() => _guardians = [..._guardians.where((g) => g.relationshipId != guardian.relationshipId)]);
  }

  void _notRemoved(GuardianRelationshipSummary guardian) {
    if (mounted) showMessage(context, "Couldn't reach the server. ${guardian.name} is still your guardian.");
  }

  @override
  Widget build(BuildContext context) {
    final contacts = context.watch<ContactsProvider>().contacts;
    final pushed = Navigator.of(context).canPop();

    return Scaffold(
      appBar: AppBar(title: const Text('Contacts'), titleSpacing: pushed ? 0 : null),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                const Notice('During an SOS, you can message these people with your location.'),
                for (final contact in contacts)
                  InfoRow(
                    title: contact.name,
                    detail: '${contact.relationship}, ${contact.phone}',
                    trailing: IconButton(
                      tooltip: 'Remove ${contact.name}',
                      icon: const Icon(Icons.close, color: HomeColors.textSecondary),
                      onPressed: () => _removeContact(contact),
                    ),
                  ),
                SectionLabel(
                  'Guardians with the app',
                  trailing: TextButton(onPressed: _inviteGuardian, child: const Text('Invite')),
                ),
                if (_loadingGuardians)
                  const Notice('Loading guardians.')
                else if (_guardiansFailed)
                  InfoRow(
                    title: "Couldn't load your guardians",
                    detail: 'Check your connection and that you are signed in',
                    onTap: _loadGuardians,
                    trailing: Text('Try again', style: HomeText.button(color: HomeColors.brandIndigo)),
                  )
                else if (_guardians.isEmpty)
                  const Notice('Guardians see your SOS and live location in their own app.')
                else
                  for (final guardian in _guardians)
                    _GuardianRow(guardian: guardian, onRemove: () => _removeGuardian(guardian)),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: _addContact, child: const Text('Add contact')),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GuardianRow extends StatelessWidget {
  final GuardianRelationshipSummary guardian;
  final VoidCallback onRemove;
  const _GuardianRow({required this.guardian, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final (status, color) = switch (guardian.status) {
      'ACTIVE' => ('Connected', HomeColors.statusGreen),
      'REVOKED' => ('Declined', HomeColors.textSecondary),
      _ => ('Invite sent', HomeColors.caution),
    };
    return InfoRow(
      icon: Icons.shield_outlined,
      title: guardian.name,
      detail: guardian.name == guardian.guardianPhoneNumber ? null : guardian.guardianPhoneNumber,
      trailing: Row(
        children: [
          Text(status, style: HomeText.section(color: color)),
          IconButton(
            tooltip: 'Remove ${guardian.name}',
            icon: const Icon(Icons.close, color: HomeColors.textSecondary),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _AddContactScreen extends StatefulWidget {
  const _AddContactScreen();

  @override
  State<_AddContactScreen> createState() => _AddContactScreenState();
}

class _AddContactScreenState extends State<_AddContactScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _relationship = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _relationship.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    if (name.isEmpty || phone.isEmpty) {
      setState(() => _error = 'Enter a name and a phone number.');
      return;
    }
    final relationship = _relationship.text.trim();
    final navigator = Navigator.of(context);
    await context.read<ContactsProvider>().addContact(
          name: name,
          phone: phone,
          relationship: relationship.isEmpty ? 'Contact' : relationship,
        );
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      title: 'Add contact',
      intro: 'Choose someone who will answer quickly.',
      error: _error,
      submitLabel: 'Add contact',
      onSubmit: _save,
      fields: [
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          style: HomeText.rowTitle(),
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          style: HomeText.rowTitle(),
          decoration: const InputDecoration(labelText: 'Phone number'),
        ),
        TextField(
          controller: _relationship,
          textCapitalization: TextCapitalization.sentences,
          onSubmitted: (_) => _save(),
          style: HomeText.rowTitle(),
          decoration: const InputDecoration(labelText: 'Relationship (optional)'),
        ),
      ],
    );
  }
}

class _InviteGuardianScreen extends StatefulWidget {
  const _InviteGuardianScreen();

  @override
  State<_InviteGuardianScreen> createState() => _InviteGuardianScreenState();
}

class _InviteGuardianScreenState extends State<_InviteGuardianScreen> {
  final _phone = TextEditingController(text: '+91');
  final _label = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _label.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final phone = _phone.text.trim();
    if (phone.length < 8) {
      setState(() => _error = "Enter the guardian's phone number with country code.");
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      final alreadyConnected =
          await guardianService.inviteGuardian(guardianPhoneNumber: phone, label: _label.text.trim());
      if (mounted) navigator.pop(alreadyConnected);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is ApiException ? e.message : "Couldn't reach the server. Check your connection and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      title: 'Invite a guardian',
      intro: 'They need a guardian account on Raksha Thunai to receive this.',
      error: _error,
      submitLabel: _sending ? 'Sending invite' : 'Send invite',
      onSubmit: _sending ? null : _send,
      fields: [
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          style: HomeText.rowTitle(),
          decoration: const InputDecoration(labelText: 'Phone number'),
        ),
        TextField(
          controller: _label,
          textCapitalization: TextCapitalization.sentences,
          style: HomeText.rowTitle(),
          decoration: const InputDecoration(labelText: 'What you call them (optional)'),
        ),
      ],
    );
  }
}
