// Auto-split (del af biblioteket padel_app)
part of '../main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Planen
//
// Træneren lægger hele træningen tidligere på dagen og sender den til
// holdet, så alle ved hvem de spiller med når de møder ind.
//
// Planen er IKKE en ny verden ved siden af tavlen. Runderne er de samme
// rækker — en plan er bare runder der er forberedt og eventuelt sendt.
// Lavede man en selvstændig plan-tabel, kunne tavlen og planen komme til
// at sige hver sit om den samme aften.
//
// Tre veje til at flytte en spiller, fordi ingen af dem virker alle
// steder: tryk-vælg-tryk (virker overalt, også med skærmlæser), træk og
// slip (hurtigst med mus), og ⇄ der bytter venstre og højre inde i et par.
// Der byttes aldrig på tværs af runder — en runde er en kamp, og man kan
// ikke bytte sig til en anden kamp.
// ─────────────────────────────────────────────────────────────────────────────

/// Kort mærke for et hold: "Talentløse 1" → T1, "Talentløse Damer" → TD.
///
/// Første bogstav i første ord plus første tegn i sidste ord. Den regel
/// rammer både tal og tilnavne, og den er på bibliotekets niveau frem for
/// inde i skærmen, så den kan prøves af.
String holdMaerkeKort(String navn) {
  final dele =
      navn.trim().split(RegExp(r'\s+')).where((d) => d.isNotEmpty).toList();
  if (dele.isEmpty) return '?';
  if (dele.length == 1) {
    final et = dele.first;
    return (et.length > 1 ? et.substring(0, 2) : et.substring(0, 1))
        .toUpperCase();
  }
  return (dele.first.substring(0, 1) + dele.last.substring(0, 1))
      .toUpperCase();
}

/// Hvem der er løftet op, og i hvilken runde. Runden er med i nøglen, for
/// et valg i runde 1 må ikke kunne bytte med nogen i runde 2.
class _PlanValg {
  final int runde;
  final TavleSpiller spiller;
  const _PlanValg(this.runde, this.spiller);
}

class PlanSkaerm extends StatefulWidget {
  final Map<String, dynamic> training;
  final TavleDeltagere deltagere;
  final TavleStart start;
  final Map<String, Set<String>> lunarMakkere;

  const PlanSkaerm({
    super.key,
    required this.training,
    required this.deltagere,
    required this.start,
    required this.lunarMakkere,
  });

  @override
  State<PlanSkaerm> createState() => _PlanSkaermState();
}

class _PlanSkaermState extends State<PlanSkaerm> {
  bool _loading = true;
  bool _busy = false;
  String? _error;

  List<TavleRunde> _runder = [];
  _PlanValg? _valgt;
  String _hint = _standardHint;
  DateTime? _sendt;

  /// Har træneren rettet i planen siden den blev dannet? Styrer om "Nyt
  /// forslag" spørger først.
  bool _rettet = false;

  int _seed = DateTime.now().millisecondsSinceEpoch % 100000;

  static const _standardHint =
      'Alle står på deres foretrukne side. Træk eller tryk på to navne '
      'for at bytte — pilene i midten bytter side i et par. Gul betyder, '
      'at en spiller står på sin modsatte side.';

  String get _tid => widget.training['id'] as String;
  List<TavleSpiller> get _spillere => widget.deltagere.spillere;
  int get _antal => _spillere.length;
  int get _baner => _antal ~/ 4;

  /// Træningens egen længde. Specifikationen siger 120 minutter, men
  /// begivenheden VED hvor længe den varer — så det tal bruges, og 120
  /// er kun reserven hvis tiderne mangler.
  int get _varighed {
    final s = widget.training['start_tid'] as String?;
    final e = widget.training['slut_tid'] as String?;
    if (s == null || e == null) return 120;
    final min = DateTime.parse(e).difference(DateTime.parse(s)).inMinutes;
    return min > 0 ? min : 120;
  }

  int get _prRunde =>
      _runder.isEmpty ? _varighed : (_varighed / _runder.length).round();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final runder = await TavleService.hentAlleRunder(_tid, _spillere);
      if (!mounted) return;
      setState(() {
        _runder = runder;
        _sendt = widget.start.opsaetning.planSendtAt;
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

  // ── Grundlaget for fordelingen ─────────────────────────────────────────

  FordelingsInput _input({
    String tilstand = 'blandet',
    Set<String> sammenIDag = const {},
    Set<String> modtFoer = const {},
    int seedTillaeg = 0,
  }) =>
      FordelingsInput(
        spillere: _spillere,
        baner: _baner,
        tilstand: tilstand,
        holdAf: widget.deltagere.holdAf,
        makkere: widget.start.opsaetning.makkere,
        lunarMakkere: widget.lunarMakkere,
        afloesere: widget.deltagere.afloesere,
        kemi: widget.start.kemi,
        favoritter: widget.start.favoritter,
        historik: widget.start.historik,
        sammenIDag: {...widget.start.spilletSammen, ...sammenIDag},
        modtFoer: {...widget.start.modtFoer, ...modtFoer},
        seed: _seed + seedTillaeg,
      );

  /// Hvad der er brugt i de ØVRIGE runder. Bruges når én runde laves om,
  /// så den ikke gentager det der står i de andre.
  ({Set<String> sammen, Set<String> modt}) _brugtUdenfor(int idx) {
    final sammen = <String>{};
    final modt = <String>{};
    for (final (i, r) in _runder.indexed) {
      if (i == idx) continue;
      for (final p in r.opstilling.parrene) {
        final n = p.noegle;
        if (n != null) sammen.add(n);
      }
      for (final b in r.opstilling.baner) {
        final a = b.par1.noegle, c = b.par2.noegle;
        if (a != null && c != null) {
          modt.add(a.compareTo(c) < 0 ? '$a#$c' : '$c#$a');
        }
      }
    }
    return (sammen: sammen, modt: modt);
  }

  // ── Antal runder ───────────────────────────────────────────────────────

  Future<void> _saetAntalRunder(int antal) async {
    if (antal < 1 || antal > 4 || antal == _runder.length) return;
    if (_antal < 4 || _antal % 4 != 0) {
      _snack(context, 'Antallet tilmeldte går ikke op i fire', _gold);
      return;
    }
    setState(() => _busy = true);
    try {
      if (antal > _runder.length) {
        // Nye runder skal kende de bestående, ellers kunne runde 3
        // gentage runde 1.
        final brugt = _brugtUdenfor(-1);
        final input = _input(
            sammenIDag: brugt.sammen, modtFoer: brugt.modt);
        final nye = fordelFlere(input, antal - _runder.length);
        final oprettet = await TavleService.opretFlereRunder(
          trainingId: _tid,
          foersteNr: _runder.isEmpty ? 1 : _runder.last.nr + 1,
          opstillinger: nye,
          tilstande: [for (var i = 0; i < nye.length; i++) 'blandet'],
          // Planen lægges på forhånd — ingen af runderne er i gang.
          startFoerste: _runder.isEmpty,
        );
        if (!mounted) return;
        setState(() {
          _runder = [..._runder, ...oprettet];
          _busy = false;
        });
      } else {
        // Fjern bagfra. Kun runder der ikke er sat i gang: en spillet
        // runde er historik og tæller med i par-overblikket.
        var tilbage = _runder.length - antal;
        final beholdt = [..._runder];
        var spaerret = false;
        while (tilbage > 0 && beholdt.isNotEmpty) {
          final sidste = beholdt.last;
          final fjernet = await TavleService.sletUstartetRunde(sidste.id);
          if (!fjernet) {
            spaerret = true;
            break;
          }
          beholdt.removeLast();
          tilbage--;
        }
        if (!mounted) return;
        setState(() {
          _runder = beholdt;
          _busy = false;
        });
        if (spaerret) {
          _snack(
              context,
              'Runde ${beholdt.last.nr} er sat i gang og kan ikke '
              'fjernes',
              _gold);
        }
      }
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(context, e.message, _danger);
    }
  }

  // ── Blandet / holdvis pr. runde ────────────────────────────────────────

  Future<void> _saetTilstand(int idx, String tilstand) async {
    final r = _runder[idx];
    if (r.tilstand == tilstand) return;
    if (widget.deltagere.holdAf.isEmpty && tilstand == 'holdvis') {
      _snack(context, 'Begivenheden er ikke knyttet til et hold', _gold);
      return;
    }
    setState(() => _busy = true);

    // KUN denne runde laves om. De andre rører vi ikke — det er hele
    // pointen med at tilstanden står på runden.
    final brugt = _brugtUdenfor(idx);
    final ny = fordel(_input(
      tilstand: tilstand,
      sammenIDag: brugt.sammen,
      modtFoer: brugt.modt,
      seedTillaeg: idx + 1,
    ));

    try {
      await TavleService.saetRundeTilstand(r.id, tilstand);
      final v = await TavleService.skrivOpstilling(r.id, ny,
          version: r.version);
      if (!mounted) return;
      setState(() {
        _runder[idx] = r.medTilstand(tilstand).medOpstilling(ny, version: v);
        _valgt = null;
        _busy = false;
        _hint = tilstand == 'holdvis'
            ? 'Runde ${r.nr} er nu holdvis — hvert hold på sin egen bane.'
            : 'Runde ${r.nr} er nu blandet på tværs af holdene.';
      });
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await _haandterSkrivefejl(e);
    }
  }

  // ── Bytte ──────────────────────────────────────────────────────────────

  Future<void> _byt(int idx, TavleSpiller a, TavleSpiller b) async {
    if (a.id == b.id) return;
    final r = _runder[idx];
    final ny = r.opstilling.byt(a, b);
    setState(() {
      _runder[idx] = r.medOpstilling(ny);
      _valgt = null;
      _rettet = true;
      _hint = '${a.navn} og ${b.navn} har byttet plads i runde ${r.nr}.';
    });
    await _skriv(idx);
  }

  Future<void> _byttSide(int idx, int bane, int par) async {
    final r = _runder[idx];
    final ny = r.opstilling.byttSide(bane, par);
    setState(() {
      _runder[idx] = r.medOpstilling(ny);
      _rettet = true;
    });
    await _skriv(idx);
  }

  void _tryk(int idx, TavleSpiller s) {
    final v = _valgt;
    if (v == null) {
      setState(() {
        _valgt = _PlanValg(idx, s);
        _hint = 'Tryk nu på den spiller i runde ${_runder[idx].nr}, '
            'som ${s.navn} skal bytte plads med.';
      });
      return;
    }
    if (v.spiller.id == s.id) {
      setState(() {
        _valgt = null;
        _hint = _standardHint;
      });
      return;
    }
    // Et tryk i en anden runde FLYTTER valget derhen frem for at bytte.
    if (v.runde != idx) {
      setState(() {
        _valgt = _PlanValg(idx, s);
        _hint = 'Tryk nu på den spiller i runde ${_runder[idx].nr}, '
            'som ${s.navn} skal bytte plads med.';
      });
      return;
    }
    unawaited(_byt(idx, v.spiller, s));
  }

  Future<void> _skriv(int idx) async {
    final r = _runder[idx];
    try {
      final v = await TavleService.skrivOpstilling(r.id, r.opstilling,
          version: r.version);
      if (mounted) {
        setState(() =>
            _runder[idx] = r.medOpstilling(r.opstilling, version: v));
      }
    } on PostgrestException catch (e) {
      if (!mounted) return;
      await _haandterSkrivefejl(e);
    }
  }

  Future<void> _haandterSkrivefejl(PostgrestException e) async {
    // 40001 = en anden har ændret planen imens. Hent forfra frem for at
    // lade skærmen vise noget andet end databasen.
    if (e.code == '40001') {
      _snack(context, 'Planen blev ændret af en anden — henter forfra',
          _gold);
      await _load();
    } else {
      _snack(context, e.message, _danger);
    }
  }

  // ── Nyt forslag ────────────────────────────────────────────────────────

  Future<void> _nytForslag() async {
    if (_runder.isEmpty) return;
    if (_rettet) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _surfaceDark,
          title: Text('Kassér dine rettelser?',
              style: _body(size: 16, weight: FontWeight.w700)),
          content: Text(
              'Du har flyttet spillere i planen. Et nyt forslag lægger '
              'alle runderne om.',
              style: _body(size: 13.5, color: _textSecondary)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Behold')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(backgroundColor: _neon),
                child: const Text('Nyt forslag')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    setState(() {
      _busy = true;
      _seed = _seed + 101;
    });

    // Rundernes tilstand bevares — det er trænerens valg, ikke
    // fordelingens.
    final tilstande = [for (final r in _runder) r.tilstand];
    final nye = fordelFlere(_input(), _runder.length, tilstande: tilstande);
    try {
      // Runderne SKRIVES om; de slettes ikke. Lavede man dem forfra,
      // ville par-overblikket miste det der er spillet.
      final opdateret = await TavleService.skrivPlan(_runder, nye);
      if (!mounted) return;
      setState(() {
        _runder = opdateret;
        _valgt = null;
        _rettet = false;
        _busy = false;
        _hint = 'Nyt forslag lagt. $_standardHint';
      });
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await _haandterSkrivefejl(e);
    }
  }

  // ── Send til holdet ────────────────────────────────────────────────────

  Future<void> _send() async {
    if (_runder.isEmpty) {
      _snack(context, 'Der er ingen runder at sende endnu', _gold);
      return;
    }
    setState(() => _busy = true);
    try {
      final antal = await TavleService.sendPlan(_tid);
      if (!mounted) return;
      setState(() {
        _sendt = DateTime.now();
        _busy = false;
      });
      if (antal < 0) {
        // Beskedtypen mangler i databasen. Planen ER markeret som sendt,
        // men ingen fik besked — og det skal ikke kaldes en succes.
        _snack(
            context,
            'Planen er markeret som sendt, men beskeden kunne ikke sendes '
            '— databasen mangler en opdatering',
            _gold);
      } else {
        _snack(
            context,
            antal == 1
                ? 'Planen er sendt — 1 spiller har fået besked'
                : 'Planen er sendt — $antal spillere har fået besked',
            _success);
      }
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(context, e.message, _danger);
    }
  }

  // ── Holdmærker ─────────────────────────────────────────────────────────

  /// Mærket for én spiller. Afløser går forud for holdet: er man med som
  /// afløser, er det den rolle der gælder i aften.
  ({String kort, String fuld, Color farve}) _maerke(TavleSpiller s) {
    if (widget.deltagere.afloesere.contains(s.id)) {
      return (kort: 'AFL', fuld: 'Afløser', farve: _success);
    }
    final hold = widget.deltagere.holdAf[s.id];
    if (hold == null) return (kort: '—', fuld: 'Uden hold', farve: _textMuted);
    return (
      kort: holdMaerkeKort(hold),
      fuld: hold,
      farve: holdFarve(widget.deltagere.holdFarve[hold])
    );
  }

  Widget _maerkeBrik(({String kort, String fuld, Color farve}) m) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: m.farve.withValues(alpha: 0.20),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(m.kort,
            style:
                _body(size: 12, weight: FontWeight.w700, color: m.farve)),
      );

  Widget _holdOverblik() {
    final tael = <String, int>{};
    var afl = 0;
    for (final s in _spillere) {
      if (widget.deltagere.afloesere.contains(s.id)) {
        afl++;
        continue;
      }
      final h = widget.deltagere.holdAf[s.id];
      if (h != null) tael[h] = (tael[h] ?? 0) + 1;
    }
    final navne = tael.keys.toList()..sort();
    final poster = <Widget>[
      for (final h in navne)
        Row(mainAxisSize: MainAxisSize.min, children: [
          _maerkeBrik((
            kort: holdMaerkeKort(h),
            fuld: h,
            farve: holdFarve(widget.deltagere.holdFarve[h])
          )),
          const SizedBox(width: 6),
          Text('$h · ${tael[h]}',
              style: _body(size: 14, color: _textSecondary)),
        ]),
      if (afl > 0)
        Row(mainAxisSize: MainAxisSize.min, children: [
          _maerkeBrik((kort: 'AFL', fuld: 'Afløser', farve: _success)),
          const SizedBox(width: 6),
          Text(afl == 1 ? 'Afløser · 1' : 'Afløsere · $afl',
              style: _body(size: 14, color: _textSecondary)),
        ]),
    ];
    if (poster.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(spacing: 10, runSpacing: 6, children: poster),
    );
  }

  // ── Spillerfelt ────────────────────────────────────────────────────────

  Widget _spillerFelt(int idx, TavleBane bane, TavlePar par, TavleSpiller s) {
    final v = _valgt;
    final erValgt = v != null && v.runde == idx && v.spiller.id == s.id;
    final erMaal = v != null && v.runde == idx && v.spiller.id != s.id;
    final forkert = par.staarForkert(s);
    final m = _maerke(s);
    final staar = par.medSide && par.erHelt
        ? (par.spillere[0].id == s.id ? 'venstre side' : 'højre side')
        : 'på banen';
    final oenske = _sideInfo(s.side).fuld.toLowerCase();

    final felt = Semantics(
      button: true,
      selected: erValgt,
      label: '${s.navn}, $staar, ${m.fuld}'
          '${forkert ? ', foretrækker $oenske – står på den anden side' : ''}',
      child: Material(
        color: erValgt ? _neon.withValues(alpha: 0.18) : _surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: _busy ? null : () => _tryk(idx, s),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: erValgt
                  ? Border.all(color: _neon, width: 1.5)
                  : erMaal
                      ? Border.all(color: _neon.withValues(alpha: 0.45))
                      : Border.all(color: Colors.transparent),
            ),
            child: Row(children: [
              const Icon(Icons.drag_indicator, size: 16, color: _textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(s.navn,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(
                        size: 15,
                        weight: FontWeight.w600,
                        color: forkert ? _gold : _textPrimary)),
              ),
              if (forkert) ...[
                const Icon(Icons.warning_amber_rounded,
                    size: 14, color: _gold),
                const SizedBox(width: 4),
              ],
              _maerkeBrik(m),
            ]),
          ),
        ),
      ),
    );

    // Træk og slip oven på tryk-og-tryk. Begge veje fører til samme
    // ombytning, så ingen af dem er en genvej man skal kende.
    return DragTarget<_PlanValg>(
      onWillAcceptWithDetails: (d) =>
          d.data.runde == idx && d.data.spiller.id != s.id,
      onAcceptWithDetails: (d) => _byt(idx, d.data.spiller, s),
      builder: (context, kandidater, _) => Draggable<_PlanValg>(
        data: _PlanValg(idx, s),
        feedback: Opacity(
          opacity: 0.9,
          child: Material(
            color: _neon.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Text(s.navn,
                  style: _body(
                      size: 14, weight: FontWeight.w700, color: _paaNeon)),
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: felt),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: kandidater.isNotEmpty ? _neon : Colors.transparent,
                width: 2),
          ),
          child: felt,
        ),
      ),
    );
  }

  Widget _tomtFelt() => Container(
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _surfaceElevated,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text('—', style: _body(size: 13, color: _textMuted)),
      );

  /// [venstre] [⇄] [højre]
  Widget _parRaekke(int idx, TavleBane bane, int parNr, TavlePar par) {
    final v = par.medSide ? par.venstre : par.spillere.elementAtOrNull(0);
    final h = par.medSide ? par.hoejre : par.spillere.elementAtOrNull(1);
    final navne = par.spillere.map((s) => s.navn).join(' og ');
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(
          child: v == null ? _tomtFelt() : _spillerFelt(idx, bane, par, v)),
      SizedBox(
        width: 36,
        height: 44,
        child: Semantics(
          button: true,
          child: IconButton(
            onPressed: _busy || !par.erHelt
                ? null
                : () => _byttSide(idx, bane.nr, parNr),
            icon: const Icon(Icons.swap_horiz, size: 18),
            color: _textSecondary,
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            tooltip: par.erHelt ? 'Byt side for $navne' : null,
          ),
        ),
      ),
      Expanded(
          child: h == null ? _tomtFelt() : _spillerFelt(idx, bane, par, h)),
    ]);
  }

  Widget _baneBlok(int idx, TavleBane bane) {
    final r = _runder[idx];
    final besked = baneBesked(
        bane, _input(tilstand: r.tilstand));
    final hold = r.erHoldvis
        ? bane.alle
            .where((s) => !widget.deltagere.afloesere.contains(s.id))
            .map((s) => widget.deltagere.holdAf[s.id])
            .whereType<String>()
            .toSet()
        : const <String>{};

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(spacing: 8, runSpacing: 2, children: [
            Text(
                hold.length == 1
                    ? 'Bane ${bane.nr} · ${hold.first}'
                    : 'Bane ${bane.nr}',
                style: _body(
                    size: 13, weight: FontWeight.w600, color: _baneTekst)),
            if (besked.advarsel != null)
              Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.warning_amber_rounded,
                    size: 13, color: _gold),
                const SizedBox(width: 4),
                Text(besked.advarsel!,
                    style: _body(
                        size: 13, weight: FontWeight.w600, color: _gold)),
              ]),
            if (besked.info != null)
              Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.check_circle_outline,
                    size: 13, color: _success),
                const SizedBox(width: 4),
                Text(besked.info!,
                    style: _body(
                        size: 13, weight: FontWeight.w600, color: _success)),
              ]),
          ]),
          const SizedBox(height: 6),
          _parRaekke(idx, bane, 1, bane.par1),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              const Expanded(child: Divider(color: _borderSubtle, height: 1)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child:
                    Text('mod', style: _body(size: 12, color: _textSecondary)),
              ),
              const Expanded(child: Divider(color: _borderSubtle, height: 1)),
            ]),
          ),
          _parRaekke(idx, bane, 2, bane.par2),
        ],
      ),
    );
  }

  /// `0:00–0:40`
  String _tidsrum(int idx) {
    String fmt(int min) => '${min ~/ 60}:${(min % 60).toString().padLeft(2, '0')}';
    return '${fmt(idx * _prRunde)}–${fmt((idx + 1) * _prRunde)}';
  }

  Widget _rundeKort(int idx) {
    final r = _runder[idx];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _surfaceDark,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Runde ${r.nr}',
                        style: _body(size: 18, weight: FontWeight.w700)),
                    Text(_tidsrum(idx),
                        style: _body(size: 14, color: _textSecondary)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: _bgBlack,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: _borderSubtle),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  _tilstandKnap(idx, 'Blandet', !r.erHoldvis, 'blandet'),
                  const SizedBox(width: 2),
                  _tilstandKnap(idx, 'Holdvis', r.erHoldvis, 'holdvis'),
                ]),
              ),
            ]),
            if (r.erHoldvis)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    'Hvert hold på sin egen bane – øv jeres '
                    'Lunar-opstillinger.',
                    style: _body(size: 13, color: _textSecondary, height: 1.4)),
              ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Text('VENSTRE',
                    style: _body(
                        size: 12,
                        weight: FontWeight.w600,
                        spacing: 1,
                        color: _textSecondary)),
              ),
              const SizedBox(width: 36),
              Expanded(
                child: Text('HØJRE',
                    style: _body(
                        size: 12,
                        weight: FontWeight.w600,
                        spacing: 1,
                        color: _textSecondary)),
              ),
            ]),
            for (final b in r.opstilling.baner) _baneBlok(idx, b),
            if (r.opstilling.baner.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('Ingen baner i denne runde',
                    style: _body(size: 13, color: _textSecondary)),
              ),
            if (r.opstilling.baenk.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(children: [
                  const Icon(Icons.airline_seat_recline_normal,
                      size: 15, color: _textMuted),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                        'Sidder over: '
                        '${r.opstilling.baenk.map((s) => s.navn).join(', ')}',
                        style: _body(size: 12.5, color: _textMuted)),
                  ),
                ]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tilstandKnap(int idx, String tekst, bool valgt, String vaerdi) =>
      Semantics(
        button: true,
        selected: valgt,
        child: Material(
          color: valgt ? _surfaceElevated : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: _busy ? null : () => _saetTilstand(idx, vaerdi),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              constraints: const BoxConstraints(minWidth: 72, minHeight: 40),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: valgt ? _neon : Colors.transparent),
              ),
              child: Text(tekst,
                  style: _body(
                      size: 15,
                      weight: FontWeight.w600,
                      color: valgt ? _neon : _textSecondary)),
            ),
          ),
        ),
      );

  Widget _rundeAntalKort() => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: _surfaceDark,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderSubtle),
        ),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Runder på ${_timer(_varighed)}',
                    style: _body(size: 16, weight: FontWeight.w600)),
                const SizedBox(height: 1),
                Text(
                    _runder.isEmpty
                        ? 'Ingen runder lagt endnu'
                        : '$_prRunde min pr. runde · $_baner '
                            '${_baner == 1 ? 'bane' : 'baner'} · alle spiller',
                    style: _body(size: 13, color: _textSecondary)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: _bgBlack,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: _borderSubtle),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _antalTrin(Icons.remove, 'Færre runder',
                  _runder.length > 1 && !_busy
                      ? () => _saetAntalRunder(_runder.length - 1)
                      : null),
              Container(
                constraints: const BoxConstraints(minWidth: 34),
                alignment: Alignment.center,
                child: Text('${_runder.length}',
                    style: _body(size: 18, weight: FontWeight.w800)),
              ),
              _antalTrin(Icons.add, 'Flere runder',
                  _runder.length < 4 && !_busy
                      ? () => _saetAntalRunder(_runder.length + 1)
                      : null),
            ]),
          ),
        ]),
      );

  Widget _antalTrin(IconData ikon, String beskrivelse, VoidCallback? onTap) =>
      Semantics(
        label: beskrivelse,
        button: true,
        enabled: onTap != null,
        child: Material(
          color: onTap == null ? Colors.transparent : _surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(ikon,
                  size: 17, color: onTap == null ? _textMuted : _textPrimary),
            ),
          ),
        ),
      );

  static String _timer(int minutter) {
    if (minutter % 60 == 0) {
      final t = minutter ~/ 60;
      return t == 1 ? '1 time' : '$t timer';
    }
    return '$minutter min';
  }

  @override
  Widget build(BuildContext context) {
    final sendt = _sendt;
    return Scaffold(
      appBar: AppBar(
        title: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('PLAN'),
          Text(
              'Træning · ${_timer(_varighed)} · $_antal tilmeldte',
              style: _body(size: 13, color: _textSecondary)),
        ]),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(error: _error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _rundeAntalKort(),
                            _holdOverblik(),
                            // Læses op af skærmlæsere når den ændrer sig.
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Semantics(
                                liveRegion: true,
                                child: Text(_hint,
                                    style: _body(
                                        size: 14,
                                        color: _textSecondary,
                                        height: 1.4)),
                              ),
                            ),
                            if (sendt != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Row(children: [
                                  const Icon(Icons.check_circle_outline,
                                      size: 16, color: _success),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                        'Planen er sendt til holdet '
                                        '${_klokken(sendt)}. Rettelser '
                                        'slår igennem med det samme.',
                                        style: _body(
                                            size: 12.5, color: _success)),
                                  ),
                                ]),
                              ),
                            for (var i = 0; i < _runder.length; i++)
                              _rundeKort(i),
                            if (_runder.isEmpty)
                              Text(
                                  'Der er ingen runder endnu. Tryk på plus '
                                  'herover for at lægge den første.',
                                  style: _body(
                                      size: 13.5, color: _textSecondary)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: const BoxDecoration(
            color: _header,
            border: Border(top: BorderSide(color: _borderSubtle)),
          ),
          child: Row(children: [
            SizedBox(
              height: 56,
              child: OutlinedButton.icon(
                onPressed: _busy || _runder.isEmpty ? null : _nytForslag,
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('Nyt forslag'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _neon,
                  side: BorderSide(color: _neon.withValues(alpha: 0.55)),
                  textStyle: _body(size: 15, weight: FontWeight.w700),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 56,
                child: FilledButton.icon(
                  onPressed: _busy || _runder.isEmpty ? null : _send,
                  icon: Icon(_sendt == null ? Icons.send : Icons.refresh,
                      size: 18),
                  label: Text(_sendt == null
                      ? 'Send til holdet'
                      : 'Send igen'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _neon,
                    foregroundColor: _paaNeon,
                    disabledBackgroundColor: _surfaceElevated,
                    disabledForegroundColor: _textMuted,
                    textStyle: _body(size: 17, weight: FontWeight.w700),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  static String _klokken(DateTime d) {
    final l = d.toLocal();
    return 'kl. ${l.hour.toString().padLeft(2, '0')}.'
        '${l.minute.toString().padLeft(2, '0')}';
  }
}
