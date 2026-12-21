// Auto-split (del af biblioteket padel_app)
// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
part of '../main.dart';

class ProfileTab extends StatefulWidget {
  final Map<String, dynamic> profile;
  final Future<void> Function() onProfileUpdated;

  /// Kaldes når en indstilling der påvirker navigationen er ændret, så
  /// stellet kan bygge bundmenuen om.
  final VoidCallback? onIndstillingerAendret;

  const ProfileTab({
    super.key,
    required this.profile,
    required this.onProfileUpdated,
    this.onIndstillingerAendret,
  });
  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  List<Map<String, dynamic>> _otherMembers = const [];

  /// De hold brugeren har et ansvar for. Tom = ikke leder, og så vises
  /// indstillingerne slet ikke.
  List<Map<String, dynamic>> _ansvarsHold = const [];
  bool _erLeder = false;
  String? _selectedP1;
  String? _selectedP2;
  bool _loadingMembers = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selectedP1 = widget.profile['makker_prio_1'] as String?;
    _selectedP2 = widget.profile['makker_prio_2'] as String?;
    _loadMembers();
    _hentAnsvar();
  }

  Future<void> _loadMembers() async {
    final userId = supabase.auth.currentUser!.id;
    // Kun holdkammerater: find brugerens hold, og hent medlemmerne af de hold.
    // Så kan fx damer og herrer ikke vælge hinanden som makkere.
    List<Map<String, dynamic>> members = const [];
    try {
      final myGm = await supabase
          .from('group_members')
          .select('group_id')
          .eq('user_id', userId);
      final myGroups = List<Map<String, dynamic>>.from(myGm as List)
          .map((r) => r['group_id'] as String)
          .toList();
      if (myGroups.isNotEmpty) {
        final gmRows = await supabase
            .from('group_members')
            .select('user_id, is_trainer')
            .inFilter('group_id', myGroups);
        // Trænere for holdet er ikke spillere og kan derfor ikke vælges som
        // makker. Er personen træner på ét af mine hold, men spiller på et
        // andet, tæller spiller-medlemskabet.
        final ids = List<Map<String, dynamic>>.from(gmRows as List)
            .where((r) => r['is_trainer'] != true)
            .map((r) => r['user_id'] as String)
            .where((id) => id != userId)
            .toSet()
            .toList();
        if (ids.isNotEmpty) {
          final profRows = await supabase
              .from('profiles')
              .select('id, navn')
              .inFilter('id', ids)
              .order('navn', ascending: true);
          members = List<Map<String, dynamic>>.from(profRows as List);
        }
      }
    } catch (_) {
      members = const [];
    }
    if (!mounted) return;
    setState(() {
      _otherMembers = members;
      _loadingMembers = false;
    });
  }

  Future<void> _saveMakkere() async {
    if (_selectedP1 != null && _selectedP1 == _selectedP2) {
      _snack(context, 'De to makkere skal være forskellige personer', Colors.orange);
      return;
    }
    setState(() => _saving = true);
    try {
      final userId = supabase.auth.currentUser!.id;
      await supabase.from('profiles').update({
        'makker_prio_1': _selectedP1,
        'makker_prio_2': _selectedP2,
      }).eq('id', userId);
      await widget.onProfileUpdated();
      if (mounted) _snack(context, 'Makkere gemt', Colors.green);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, Colors.red);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  /// Hvilke hold har jeg ansvar for? Admin ser alle; øvrige kun de hold
  /// hvor de er kaptajn eller træner.
  Future<void> _hentAnsvar() async {
    final uid = widget.profile['id'] as String;
    final rolle = widget.profile['rolle'] as String?;
    final staff = rolle == 'admin' || rolle == 'træner';
    // Rollen alene gør én til leder. Sættes FØR opslaget, så et fejlet
    // netværkskald ikke kan skjule indstillingerne for en admin.
    if (staff && mounted) setState(() => _erLeder = true);
    try {
      final gm = List<Map<String, dynamic>>.from(await supabase
          .from('group_members')
          .select('group_id, is_captain, is_trainer')
          .eq('user_id', uid) as List);
      final mine = <String>{
        for (final r in gm)
          if (r['is_captain'] == true || r['is_trainer'] == true)
            r['group_id'] as String
      };
      if (!staff && mine.isEmpty) return;

      final grupper = List<Map<String, dynamic>>.from(await supabase
          .from('groups')
          .select('id, navn, farve, sort')
          .order('sort', ascending: true) as List);
      if (!mounted) return;
      setState(() {
        _erLeder = staff || mine.isNotEmpty;
        _ansvarsHold = staff
            ? grupper
            : grupper.where((g) => mine.contains(g['id'])).toList();
      });
    } catch (_) {}
  }

  @override
  Widget _indstillingerKort() {
    final uid = widget.profile['id'] as String;
    final somStart = Indstillinger.dashboardSomStart(uid);
    final valgtHold = Indstillinger.dashboardHold(uid);
    final holdNavn = valgtHold == null
        ? 'Alle hold'
        : (_ansvarsHold.firstWhere((g) => g['id'] == valgtHold,
                orElse: () => const {})['navn'] as String?) ??
            'Alle hold';

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Icon(Icons.speed_outlined, size: 17, color: _neon),
            const SizedBox(width: 9),
            Text('DASHBOARD',
                style: _cond(size: 17, weight: FontWeight.w800)),
          ]),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: somStart,
            onChanged: (v) {
              Indstillinger.saetDashboardSomStart(uid, v);
              setState(() {});
              widget.onIndstillingerAendret?.call();
            },
            title: Text('Brug Dashboard som startskærm på mobil',
                style: _body(size: 14, weight: FontWeight.w600)),
            subtitle: Text(
                somStart
                    ? 'Appen åbner på Dashboardet'
                    : 'Appen åbner på Oversigten som hidtil. '
                        'På PC vises Dashboardet altid.',
                style: _body(size: 11.5, color: _textSecondary)),
            activeThumbColor: _neon,
          ),
          // Vises for ALLE ledere, også med ét hold, og uafhængigt af
          // kontakten ovenfor: holdet gælder Dashboardet uanset hvordan man
          // er kommet derind — fane, genvej i topbaren eller PC-sidebaren.
          if (_ansvarsHold.isNotEmpty) ...[
            const Divider(height: 8, color: _borderSubtle),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Standard hold på Dashboard',
                  style: _body(size: 14, weight: FontWeight.w600)),
              subtitle: Text('$holdNavn · gælder overalt på Dashboardet',
                  style: _body(size: 11.5, color: _textSecondary)),
              trailing: const Icon(Icons.expand_more, color: _textMuted),
              onTap: _vaelgStandardHold,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _vaelgStandardHold() async {
    final uid = widget.profile['id'] as String;
    final nu = Indstillinger.dashboardHold(uid);
    final valgt = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        Widget punkt(String? id, String navn, Color farve) {
          final aktiv = nu == id;
          return InkWell(
            onTap: () => Navigator.of(ctx).pop(id ?? ''),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: aktiv ? _neon.withValues(alpha: 0.14) : _surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: aktiv ? _neon : _borderSubtle),
              ),
              child: Row(children: [
                Container(
                  width: 11,
                  height: 11,
                  decoration:
                      BoxDecoration(color: farve, shape: BoxShape.circle),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(navn,
                      style: _body(size: 14, weight: FontWeight.w600)),
                ),
                if (aktiv) const Icon(Icons.check, size: 18, color: _neon),
              ]),
            ),
          );
        }

        return SafeArea(
          top: false,
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _borderSubtle),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('STANDARD HOLD',
                    style: _cond(size: 20, weight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text('Hvilket hold Dashboardet åbner på',
                    style: _body(size: 12.5, color: _textSecondary)),
                const SizedBox(height: 14),
                punkt(null, 'Alle hold', _neon),
                for (final g in _ansvarsHold)
                  punkt(g['id'] as String, g['navn'] as String,
                      holdFarve(g['farve'])),
              ],
            ),
          ),
        );
      },
    );
    if (valgt == null || !mounted) return;
    // '' betyder "Alle hold"; null ville ikke kunne skelnes fra at arket
    // blev lukket uden valg.
    Indstillinger.saetDashboardHold(uid, valgt.isEmpty ? null : valgt);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                _ProfileCard(profile: widget.profile),
                const SizedBox(height: 16),
                if (_erLeder) ...[
                  _indstillingerKort(),
                  const SizedBox(height: 16),
                ],
                if (_loadingMembers)
                  const Center(child: Padding(
                    padding: EdgeInsets.all(32),
                    child: CircularProgressIndicator(),
                  ))
                else
                  _MakkerCard(
                    members: _otherMembers,
                    selectedP1: _selectedP1,
                    selectedP2: _selectedP2,
                    saving: _saving,
                    onChangedP1: (v) => setState(() => _selectedP1 = v),
                    onChangedP2: (v) => setState(() => _selectedP2 = v),
                    onSave: _saveMakkere,
                  ),
                const SizedBox(height: 16),
                _SideCard(
                  valgt: widget.profile['spiller_side'] as String?,
                  onGemt: widget.onProfileUpdated,
                ),
                const SizedBox(height: 16),
                const _ChangePasswordCard(),
                const SizedBox(height: 16),
                const _NotificationCard(),
                const SizedBox(height: 16),
                _CalendarSyncCard(userId: widget.profile['id'] as String),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Min side på banen — bruges når der stilles hold
// ─────────────────────────────────────────────────────────────────────────────

class _SideCard extends StatefulWidget {
  final String? valgt;
  final Future<void> Function() onGemt;
  const _SideCard({required this.valgt, required this.onGemt});
  @override
  State<_SideCard> createState() => _SideCardState();
}

class _SideCardState extends State<_SideCard> {
  late String? _valgt = widget.valgt;
  bool _gemmer = false;

  Future<void> _saet(String? v) async {
    if (v == _valgt) return;
    final foer = _valgt;
    setState(() { _valgt = v; _gemmer = true; });
    try {
      await supabase
          .from('profiles')
          .update({'spiller_side': v})
          .eq('id', supabase.auth.currentUser!.id);
      await widget.onGemt();
      if (mounted) _snack(context, 'Side gemt', Colors.green);
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(() => _valgt = foer);
        _snack(context, e.message, Colors.red);
      }
    } finally {
      if (mounted) setState(() => _gemmer = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.swap_horiz, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Min side på banen',
                    style: theme.textTheme.titleMedium),
              ),
              if (_gemmer)
                const SizedBox(
                    width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            const SizedBox(height: 4),
            Text('Bruges når der stilles hold. Har du ikke sat den, kan '
                'træneren udfylde den for dig.',
                style: theme.textTheme.bodySmall),
            const SizedBox(height: 14),
            Row(children: [
              for (final v in const ['venstre', 'hoejre', 'begge'])
                Builder(builder: (_) {
                  final info = _sideInfo(v);
                  final aktiv = _valgt == v;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: _gemmer ? null : () => _saet(v),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: aktiv
                                ? info.farve.withValues(alpha: 0.18)
                                : _surfaceElevated,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: aktiv ? info.farve : _borderSubtle),
                          ),
                          child: Text(info.fuld,
                              style: _body(
                                  size: 13,
                                  weight: FontWeight.w700,
                                  color: aktiv ? info.farve : _textSecondary)),
                        ),
                      ),
                    ),
                  );
                }),
            ]),
            if (_valgt != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _gemmer ? null : () => _saet(null),
                  style: TextButton.styleFrom(foregroundColor: _textMuted),
                  child: const Text('Ryd valg'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Skift adgangskode — selvbetjening for logget-ind bruger
// ─────────────────────────────────────────────────────────────────────────────

class _ChangePasswordCard extends StatefulWidget {
  const _ChangePasswordCard();
  @override
  State<_ChangePasswordCard> createState() => _ChangePasswordCardState();
}

class _ChangePasswordCardState extends State<_ChangePasswordCard> {
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  bool _saving = false;
  bool _obscure = true;

  @override
  void dispose() {
    _pass.dispose();
    _pass2.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final p = _pass.text;
    if (p.length < 6) {
      _snack(context, 'Kodeordet skal være mindst 6 tegn', Colors.orange);
      return;
    }
    if (p != _pass2.text) {
      _snack(context, 'De to kodeord er ikke ens', Colors.orange);
      return;
    }
    setState(() => _saving = true);
    try {
      await supabase.auth.updateUser(UserAttributes(password: p));
      if (!mounted) return;
      _pass.clear();
      _pass2.clear();
      FocusScope.of(context).unfocus();
      _snack(context, 'Adgangskode ændret ✓', Colors.green);
    } on AuthException catch (e) {
      if (mounted) _snack(context, e.message, Colors.red);
    } catch (e) {
      if (mounted) _snack(context, 'Kunne ikke ændre kodeord: $e', Colors.red);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.lock_outline, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Skift adgangskode',
                      style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('Vælg et nyt kodeord til din konto.',
                style: theme.textTheme.bodySmall),
            const SizedBox(height: 16),
            TextField(
              controller: _pass,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: 'Nyt kodeord',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  icon: Icon(_obscure
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pass2,
              obscureText: _obscure,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              decoration: const InputDecoration(
                labelText: 'Gentag nyt kodeord',
                prefixIcon: Icon(Icons.lock_outline),
              ),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check),
                label: Text(_saving ? 'Gemmer…' : 'Gem nyt kodeord'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Push-notifikationer — eksplicit "Aktivér"-knap (supplerer auto-prompten)
// ─────────────────────────────────────────────────────────────────────────────

class _NotificationCard extends StatefulWidget {
  const _NotificationCard();
  @override
  State<_NotificationCard> createState() => _NotificationCardState();
}

class _NotificationCardState extends State<_NotificationCard> {
  bool _busy = false;

  /// Hænger denne enhed sammen med den bruger vi sender til? Null = ikke
  /// hentet endnu.
  PushKobling? _kobling;

  @override
  void initState() {
    super.initState();
    unawaited(_hentKobling());
  }

  Future<void> _hentKobling() async {
    final k = await NotificationService.hentKobling();
    if (mounted) setState(() => _kobling = k);
  }

  Future<void> _enable() async {
    setState(() => _busy = true);
    final svar = await NotificationService.requestPermissionAndSaveToken();
    if (!mounted) return;
    setState(() => _busy = false);
    // Tilstanden kan være ændret uanset udfaldet — også når det mislykkes.
    unawaited(_hentKobling());

    if (svar.ok) {
      _snack(context, 'Notifikationer aktiveret 🎾', _success);
      return;
    }
    if (svar.resultat == PushResult.notConfigured) {
      _snack(context, 'Notifikationer er ikke sat op endnu (mangler App ID).',
          _gold);
      return;
    }
    if (svar.resultat == PushResult.noUser) {
      _snack(context, 'Du skal være logget ind.', _gold);
      return;
    }
    // Alt andet: vis HVAD der gik galt. En snack på to linjer kunne ikke
    // bære forklaringen, og "noget gik galt" kan man hverken handle på
    // eller fejlsøge ud fra.
    await visPushFejl(context, svar);
  }


  /// Status for NETOP denne enhed.
  ///
  /// Uden den kan man ikke se forskel på "ikke tilmeldt" og "tilmeldt, men
  /// beskederne sendes til en anden enhed" — og det var præcis dér fejlen
  /// sad: id'et blev gemt, men afsendelsen ramte noget andet.
  Widget _koblingsFelt(PushKobling k) {
    final farve = k.erKoblet
        ? _success
        : k.erBlokeret
            ? _danger
            : _gold;
    final ikon = k.erKoblet
        ? Icons.check_circle_outline
        : k.erBlokeret
            ? Icons.notifications_off_outlined
            : Icons.warning_amber_rounded;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: farve.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: farve.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(ikon, size: 17, color: farve),
            const SizedBox(width: 9),
            Expanded(
              child: Text(k.overskrift,
                  style: _body(
                      size: 13.5, weight: FontWeight.w700, color: farve)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(k.forklaring,
              style: _body(size: 12.5, color: _textSecondary, height: 1.4)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: SelectableText(k.teknisk,
                  style: _body(size: 10.5, color: _textMuted)),
            ),
            IconButton(
              onPressed: _busy ? null : _hentKobling,
              icon: const Icon(Icons.refresh, size: 16, color: _textMuted),
              visualDensity: VisualDensity.compact,
              tooltip: 'Tjek igen',
            ),
          ]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notifications_active_outlined,
                    color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Push-notifikationer',
                      style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Få besked direkte på telefonen om nye træninger, kampe, '
              'afstemninger og bøder. På iPhone kræver det, at appen er '
              'føjet til hjemmeskærmen (iOS 16.4+).',
              style: theme.textTheme.bodySmall,
            ),
            if (_kobling != null) ...[
              const SizedBox(height: 14),
              _koblingsFelt(_kobling!),
            ],
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _busy ? null : _enable,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.notifications_active_outlined),
                label: Text(_busy
                    ? 'Aktiverer…'
                    : (_kobling?.harAbonnement ?? false)
                        ? 'Forny tilmelding'
                        : 'Aktivér notifikationer'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Kalender-synkronisering — abonnement på Edge Function-feed
// ─────────────────────────────────────────────────────────────────────────────

class _CalendarSyncCard extends StatefulWidget {
  final String userId;
  const _CalendarSyncCard({required this.userId});
  @override
  State<_CalendarSyncCard> createState() => _CalendarSyncCardState();
}

class _CalendarSyncCardState extends State<_CalendarSyncCard> {
  static const _prefKey = 'calendar_sync_enabled';
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    _enabled = platformStorageGet(_prefKey) == 'true';
  }

  String get _feedUrl =>
      '$_supabaseUrl/functions/v1/calendar-feed?token=${widget.userId}';

  void _toggle(bool v) {
    setState(() => _enabled = v);
    platformStorageSet(_prefKey, v.toString());
  }

  Future<void> _copyUrl() async {
    await Clipboard.setData(ClipboardData(text: _feedUrl));
    if (mounted) _snack(context, 'URL kopieret', Colors.green.shade400);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.calendar_month, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Automatisk kalender-synkronisering',
                      style: theme.textTheme.titleMedium),
                ),
                Switch(value: _enabled, onChanged: _toggle),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _enabled
                  ? 'Holdets begivenheder synkroniseres automatisk. '
                    'Abonnér på din personlige URL nedenfor — nye '
                    'træninger/kampe dukker op af sig selv i din kalender.'
                  : 'Tænd kontakten for at abonnere på en personlig '
                    'kalender-feed med alle holdets begivenheder.',
              style: theme.textTheme.bodySmall,
            ),
            if (_enabled) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: _surfaceElevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _borderSubtle),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.link, size: 18, color: _neon),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        _feedUrl,
                        style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: _textPrimary),
                        maxLines: 2,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: _copyUrl,
                      icon: const Icon(Icons.content_copy, size: 16),
                      label: const Text('Kopiér'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        minimumSize: const Size(0, 38),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('Sådan abonnerer du',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              const _SubInstruction(
                icon: Icons.event,
                title: 'Google Calendar',
                steps: 'Indstillinger → Tilføj kalender → '
                       'Fra URL → indsæt URL → Tilføj kalender',
              ),
              const SizedBox(height: 6),
              const _SubInstruction(
                icon: Icons.apple,
                title: 'iPhone / Apple Calendar',
                steps: 'iOS: Indstillinger → Kalender → Konti → '
                       'Tilføj konto → Andet → Tilføj abonneret '
                       'kalender → indsæt URL.\n'
                       'Mac: Kalender → Fil → Nyt kalender-'
                       'abonnement → indsæt URL.',
              ),
              const SizedBox(height: 6),
              const _SubInstruction(
                icon: Icons.business,
                title: 'Outlook',
                steps: 'Tilføj kalender → Abonner fra webben → '
                       'indsæt URL → Importér',
              ),
              const SizedBox(height: 8),
              Text(
                'Kalenderen opdaterer sig automatisk hver time '
                '(afhænger af klienten — Google er typisk 6-24 t, '
                'Apple/Outlook hver time).',
                style: theme.textTheme.bodySmall?.copyWith(
                    color: _textMuted, fontStyle: FontStyle.italic),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SubInstruction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String steps;
  const _SubInstruction({
    required this.icon,
    required this.title,
    required this.steps,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: _neon),
          const SizedBox(width: 10),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: theme.textTheme.bodySmall?.copyWith(color: _textPrimary),
                children: [
                  TextSpan(
                    text: '$title — ',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextSpan(text: steps,
                      style: TextStyle(color: _textSecondary)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  final Map<String, dynamic> profile;
  const _ProfileCard({required this.profile});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final navn = profile['navn'] as String;
    final email = profile['email'] as String;
    final rolle = profile['rolle'] as String;
    final (roleLabel, roleBg, roleFg) = switch (rolle) {
      'admin'  => ('ADMIN', _gold, _onGold),
      'træner' => ('TRÆNER', _info, Colors.white),
      _        => ('MEDLEM', _surfaceElevated, _textSecondary),
    };

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_surfaceElevated, _surfaceDark],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderSubtle),
      ),
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            width: 56, height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _neon,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: _neon.withValues(alpha: 0.35), blurRadius: 14),
              ],
            ),
            child: Text(
              navn.isNotEmpty ? navn[0].toUpperCase() : '?',
              style: _cond(size: 26, weight: FontWeight.w800, color: Colors.white),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(navn.toUpperCase(),
                    style: theme.textTheme.titleLarge,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(email,
                    style: theme.textTheme.bodyMedium?.copyWith(color: _textSecondary),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: roleBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(roleLabel,
                      style: _body(
                          size: 10,
                          weight: FontWeight.w800,
                          spacing: 0.8,
                          color: roleFg)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MakkerCard extends StatelessWidget {
  final List<Map<String, dynamic>> members;
  final String? selectedP1;
  final String? selectedP2;
  final bool saving;
  final ValueChanged<String?> onChangedP1;
  final ValueChanged<String?> onChangedP2;
  final VoidCallback onSave;
  const _MakkerCard({
    required this.members,
    required this.selectedP1,
    required this.selectedP2,
    required this.saving,
    required this.onChangedP1,
    required this.onChangedP2,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Mine faste makkere', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('Du kan kun vælge makkere fra dit eget hold. Bruges af '
                'synergi-rapporten til at finde dine stærkeste hold.',
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 24),
            if (members.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _gold.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _gold.withValues(alpha: 0.35)),
                ),
                child: Row(children: [
                  const Icon(Icons.info_outline, size: 18, color: _gold),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Du er ikke på et hold med andre spillere endnu — så der '
                      'er ingen at vælge som makker. Kontakt en træner/admin.',
                      style: _body(size: 12, color: _textSecondary),
                    ),
                  ),
                ]),
              )
            else ...[
              _MakkerDropdown(label: 'Prioritet 1 makker',
                  value: selectedP1, members: members, onChanged: onChangedP1),
              const SizedBox(height: 16),
              _MakkerDropdown(label: 'Prioritet 2 makker',
                  value: selectedP2, members: members, onChanged: onChangedP2),
            ],
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: saving || members.isEmpty ? null : onSave,
                icon: saving
                    ? const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined),
                label: Text(saving ? 'Gemmer…' : 'Gem makkere'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MakkerDropdown extends StatelessWidget {
  final String label;
  final String? value;
  final List<Map<String, dynamic>> members;
  final ValueChanged<String?> onChanged;
  const _MakkerDropdown({
    required this.label,
    required this.value,
    required this.members,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    // Undgå crash hvis et tidligere valgt (nu ikke-holdkammerat) navn ikke
    // længere findes i listen — vis "Ingen valgt" i stedet.
    final effectiveValue =
        members.any((m) => m['id'] == value) ? value : null;
    return DropdownButtonFormField<String?>(
      value: effectiveValue,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.people_outline),
      ),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('— Ingen valgt —',
              style: TextStyle(fontStyle: FontStyle.italic)),
        ),
        ...members.map((m) => DropdownMenuItem<String?>(
              value: m['id'] as String,
              child: Text(m['navn'] as String),
            )),
      ],
      onChanged: onChanged,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tab 2: Træninger — medlemsvisning
// ─────────────────────────────────────────────────────────────────────────────

