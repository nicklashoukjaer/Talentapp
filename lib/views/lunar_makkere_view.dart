// Auto-split (del af biblioteket padel_app)
part of '../main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Lunar-makkere
//
// Hvem spiller man med i Lunar Ligaen? Typisk to-tre forskellige, og det
// er dem fordelingen holder sig til i Lunar-tilstand.
//
// Afløser de gamle faste par, som bandt én spiller til ÉN makker. Her er
// loftet tre, og forholdet er GENSIDIGT: sætter man Fuglsang på Kesse,
// står Kesse også på Fuglsang. Det er én række i databasen, så de to ikke
// kan nå at være uenige om det.
//
// Sættes op pr. hold, og pr. spiller — ikke pr. træning. Derfor vises
// alle holdets medlemmer, også dem der ikke er med i aften.
// ─────────────────────────────────────────────────────────────────────────────

class LunarMakkereSkaerm extends StatefulWidget {
  /// Begivenhedens hold. Er der flere, får hvert sit afsnit.
  final List<String> gruppeIds;

  const LunarMakkereSkaerm({super.key, required this.gruppeIds});

  @override
  State<LunarMakkereSkaerm> createState() => _LunarMakkereSkaermState();
}

class _LunarMakkereSkaermState extends State<LunarMakkereSkaerm> {
  bool _loading = true;
  bool _busy = false;
  String? _error;

  /// Holdene, i navnerækkefølge.
  List<Map<String, dynamic>> _hold = const [];

  /// groupId → medlemmer.
  Map<String, List<TavleSpiller>> _medlemmer = const {};

  /// groupId → parnøgler.
  final Map<String, Set<String>> _par = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final hold = await TavleService.hentHoldNavne(widget.gruppeIds);
      final medl = await TavleService.hentHoldMedlemmer(widget.gruppeIds);
      final raekker = await TavleService.hentLunarPerHold(widget.gruppeIds);
      if (!mounted) return;
      _par.clear();
      for (final r in raekker) {
        (_par[r['group_id'] as String] ??= {}).add(parNoegle(
            r['spiller_lav'] as String, r['spiller_hoej'] as String));
      }
      setState(() {
        _hold = hold;
        _medlemmer = medl;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  // ── Opslag ─────────────────────────────────────────────────────────────

  /// Makkerne for én spiller på ét hold.
  List<TavleSpiller> _makkereFor(String groupId, String uid) {
    final folk = {for (final s in _medlemmer[groupId] ?? const []) s.id: s};
    final ud = <TavleSpiller>[];
    for (final n in _par[groupId] ?? const <String>{}) {
      final dele = n.split('|');
      if (dele[0] == uid && folk[dele[1]] != null) ud.add(folk[dele[1]]!);
      if (dele[1] == uid && folk[dele[0]] != null) ud.add(folk[dele[0]]!);
    }
    ud.sort((a, b) => a.navn.compareTo(b.navn));
    return ud;
  }

  int _antalMedMakkere(String groupId) {
    final folk = _medlemmer[groupId] ?? const <TavleSpiller>[];
    return folk.where((s) => _makkereFor(groupId, s.id).isNotEmpty).length;
  }

  // ── Handlinger ─────────────────────────────────────────────────────────

  Future<void> _tilfoej(String groupId, TavleSpiller spiller) async {
    final alle = _medlemmer[groupId] ?? const <TavleSpiller>[];
    final har = _makkereFor(groupId, spiller.id).map((s) => s.id).toSet();
    final valg = alle
        .where((s) => s.id != spiller.id && !har.contains(s.id))
        .toList();

    if (valg.isEmpty) {
      _snack(context, 'Der er ingen flere på holdet at vælge', _gold);
      return;
    }

    final makker = await showModalBottomSheet<TavleSpiller>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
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
              Text('MAKKER TIL ${spiller.navn.toUpperCase()}',
                  style: _cond(size: 19, weight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                  'Forholdet er gensidigt — ${spiller.navn} kommer også '
                  'til at stå på den du vælger.',
                  style: _body(size: 11.5, color: _textMuted)),
              const SizedBox(height: 10),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final s in valg)
                      ListTile(
                        onTap: () => Navigator.pop(ctx, s),
                        leading: _InitialAvatar(navn: s.navn, size: 30),
                        title: Text(s.navn,
                            style: _body(size: 14, weight: FontWeight.w600)),
                        trailing: _sideBrik(s.side),
                        subtitle: Text(
                            '${_makkereFor(groupId, s.id).length} af 3 '
                            'makkere',
                            style: _body(size: 11, color: _textMuted)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
    if (makker == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await TavleService.gemLunarMakker(groupId, spiller.id, makker.id);
      if (!mounted) return;
      setState(() {
        (_par[groupId] ??= {}).add(parNoegle(spiller.id, makker.id));
        _busy = false;
      });
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      // Trigger'en i databasen holder loftet på tre. Beskeden derfra
      // nævner spilleren ved navn, så den vises som den er.
      _snack(context, e.message, _gold);
    }
  }

  Future<void> _fjern(
      String groupId, TavleSpiller spiller, TavleSpiller makker) async {
    setState(() => _busy = true);
    try {
      await TavleService.sletLunarMakker(groupId, spiller.id, makker.id);
      if (!mounted) return;
      setState(() {
        _par[groupId]?.remove(parNoegle(spiller.id, makker.id));
        _busy = false;
      });
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(context, e.message, _danger);
    }
  }

  // ── Visning ────────────────────────────────────────────────────────────

  Widget _sideBrik(String? side) {
    final info = _sideInfo(side);
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: info.farve.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(info.kort,
          style:
              _body(size: 10.5, weight: FontWeight.w800, color: info.farve)),
    );
  }

  /// En makker som en lille brik med kryds.
  Widget _makkerBrik(
          String groupId, TavleSpiller spiller, TavleSpiller makker) =>
      Padding(
        padding: const EdgeInsets.only(right: 6, bottom: 6),
        child: Material(
          color: _neon.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            onTap: _busy ? null : () => _fjern(groupId, spiller, makker),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.fromLTRB(11, 7, 7, 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: _neon.withValues(alpha: 0.5)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(makker.navn,
                    style: _body(
                        size: 12.5, weight: FontWeight.w700, color: _neon)),
                const SizedBox(width: 5),
                Semantics(
                  label: 'Fjern ${makker.navn} som makker for ${spiller.navn}',
                  button: true,
                  child: const Icon(Icons.close, size: 14, color: _neon),
                ),
              ]),
            ),
          ),
        ),
      );

  Widget _spillerRaekke(String groupId, TavleSpiller s) {
    final makkere = _makkereFor(groupId, s.id);
    final plads = 3 - makkere.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 7),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            _InitialAvatar(navn: s.navn, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Text(s.navn,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(size: 14.5, weight: FontWeight.w600)),
            ),
            _sideBrik(s.side),
            const SizedBox(width: 8),
            Text('${makkere.length}/3',
                style: _body(
                    size: 12,
                    weight: FontWeight.w700,
                    color: makkere.isEmpty ? _textMuted : _textSecondary)),
          ]),
          const SizedBox(height: 9),
          Wrap(children: [
            for (final m in makkere) _makkerBrik(groupId, s, m),
            if (plads > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    onTap: _busy ? null : () => _tilfoej(groupId, s),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: _borderSubtle),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.add, size: 14, color: _textMuted),
                        const SizedBox(width: 5),
                        Text('Tilføj makker',
                            style: _body(size: 12.5, color: _textSecondary)),
                      ]),
                    ),
                  ),
                ),
              ),
            if (makkere.isEmpty && plads == 3)
              const SizedBox.shrink(),
          ]),
        ],
      ),
    );
  }

  Widget _holdKort(Map<String, dynamic> h) {
    final gid = h['id'] as String;
    final folk = _medlemmer[gid] ?? const <TavleSpiller>[];
    final farve = holdFarve(h['farve']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        decoration: BoxDecoration(
          color: _surfaceDark,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 11),
              child: Row(children: [
                Container(
                  width: 4,
                  height: 20,
                  decoration: BoxDecoration(
                    color: farve,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text((h['navn'] as String? ?? '?').toUpperCase(),
                      style: _cond(size: 17, weight: FontWeight.w800)),
                ),
                Text('${_antalMedMakkere(gid)} af ${folk.length} har makkere',
                    style: _body(size: 11.5, color: _textSecondary)),
              ]),
            ),
            if (folk.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: Text('Ingen medlemmer på holdet endnu',
                    style: _body(size: 12.5, color: _textMuted)),
              )
            else
              for (final s in folk) _spillerRaekke(gid, s),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('LUNAR-MAKKERE')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(error: _error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Text(
                                  'Hver spiller kan have op til tre '
                                  'Lunar-makkere. I Lunar-tilstand skifter '
                                  'tavlen mellem dem fra runde til runde, så '
                                  'man øver alle sine opstillinger.\n\n'
                                  'Vælger du en makker, står du også på '
                                  'hendes liste — det er samme forhold set '
                                  'fra to sider.',
                                  style: _body(
                                      size: 12.5,
                                      color: _textSecondary,
                                      height: 1.45)),
                            ),
                            if (_hold.isEmpty)
                              Text(
                                  'Begivenheden er ikke knyttet til et hold, '
                                  'så der kan ikke sættes Lunar-makkere op.',
                                  style:
                                      _body(size: 13, color: _textSecondary))
                            else
                              for (final h in _hold) _holdKort(h),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
