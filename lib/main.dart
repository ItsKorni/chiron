import 'dart:convert';
import 'dart:math';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Standard-URL zur Pack-Übersicht deiner Website (index.json).
const defaultIndexUrl = 'https://itskorni.github.io/chiron/packs/index.json';

// ---------- Modelle ----------
class Word {
  final String es, de;
  Word(this.es, this.de);
}

class Pack {
  final String id, name;
  final List<Word> words;
  Pack(this.id, this.name, this.words);

  factory Pack.fromJson(dynamic j) {
    if (j is! Map || j['words'] is! List) {
      throw const FormatException('Ungültiges Pack: "words" fehlt');
    }
    final name = (j['name'] ?? 'Pack').toString();
    final id = (j['id'] ?? name).toString();
    final words = (j['words'] as List)
        .map((w) => Word(w['es'].toString(), w['de'].toString()))
        .toList();
    if (words.isEmpty) throw const FormatException('Pack ist leer');
    return Pack(id, name, words);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'words': [for (final w in words) {'es': w.es, 'de': w.de}]
      };
}

class Item {
  final Pack pack;
  final Word word;
  Item(this.pack, this.word);
  String get key => '${pack.id}|${word.es}';
}

// ---------- Speicher & Lernlogik (Leitner-System) ----------
const _intervalDays = [0, 1, 3, 7, 21]; // Box 0..4

class Store extends ChangeNotifier {
  late SharedPreferences _p;
  List<Pack> packs = [];
  Map<String, dynamic> prog = {}; // key -> {b: box, d: fälligkeit (ms)}
  final _rnd = Random();

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final raw = _p.getString('packs');
    if (raw != null) {
      packs = (jsonDecode(raw) as List).map(Pack.fromJson).toList();
    }
    final pr = _p.getString('prog');
    if (pr != null) prog = jsonDecode(pr);
  }

  void _save() {
    _p.setString('packs', jsonEncode(packs.map((e) => e.toJson()).toList()));
    _p.setString('prog', jsonEncode(prog));
    notifyListeners();
  }

  void addPack(Pack p) {
    packs.removeWhere((e) => e.id == p.id);
    packs.add(p);
    _save();
  }

  void removePack(Pack p) {
    packs.remove(p);
    prog.removeWhere((k, _) => k.startsWith('${p.id}|'));
    _save();
  }

  int box(Item i) => prog[i.key]?['b'] ?? 0;
  bool isDue(Item i) {
    final d = prog[i.key]?['d'];
    return d == null || DateTime.now().millisecondsSinceEpoch >= d;
  }

  int learned(Pack p) =>
      p.words.where((w) => box(Item(p, w)) >= 3).length;

  void answer(Item i, bool correct) {
    final b = correct ? min(box(i) + 1, 4) : 0;
    final due = DateTime.now()
        .add(Duration(days: _intervalDays[b]))
        .millisecondsSinceEpoch;
    prog[i.key] = {'b': b, 'd': due};
    _save();
  }

  /// Wählt Vokabeln: fällige und schwache zuerst, dann gemischt.
  List<Item> session(List<Item> source, {int n = 15}) {
    final list = [...source]..shuffle(_rnd);
    list.sort((a, b) {
      final da = isDue(a) ? 0 : 1, db = isDue(b) ? 0 : 1;
      return da != db ? da - db : box(a) - box(b);
    });
    return (list.take(n).toList())..shuffle(_rnd);
  }

  List<Item> get allItems =>
      [for (final p in packs) for (final w in p.words) Item(p, w)];
}

final store = Store();

// ---------- App ----------
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.load();
  runApp(MaterialApp(
    title: 'Chiron',
    theme: ThemeData(
        colorSchemeSeed: const Color.fromARGB(255, 52, 255, 34), useMaterial3: true),
    home: const HomePage(),
  ));
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  void initState() {
    super.initState();
    store.addListener(_r);
  }

  @override
  void dispose() {
    store.removeListener(_r);
    super.dispose();
  }

  void _r() => setState(() {});

  void _snack(String m) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(m)));

  Future<void> _practice(List<Item> items) async {
    if (items.isEmpty) return _snack('Lade zuerst ein Pack.');
    final s = await askSettings(context);
    if (s == null || !mounted) return;
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                PracticePage(items: items, mode: s.$1, dir: s.$2)));
  }

  Future<void> _upload() async {
    try {
      final res = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['json'],
          allowMultiple: true,
          withData: true);
      if (res == null) return;
      for (final f in res.files) {
        store.addPack(Pack.fromJson(jsonDecode(utf8.decode(f.bytes!))));
      }
      _snack('${res.files.length} Pack(s) importiert');
    } catch (e) {
      _snack('Fehler beim Import: $e');
    }
  }

  Future<dynamic> _getJson(String url) async {
    final r = await http.get(Uri.parse(url));
    if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<void> _download() async {
    final ctrl = TextEditingController(text: defaultIndexUrl);
    final url = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Von Website laden'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
              labelText: 'URL (Pack-Datei oder index.json)'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(c, ctrl.text.trim()),
              child: const Text('Laden')),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    try {
      final j = await _getJson(url);
      if (j is Map && j['packs'] is List) {
        // Übersicht: Nutzer wählt ein Pack aus
        final entries = (j['packs'] as List).cast<Map>();
        if (!mounted) return;
        final chosen = await showDialog<Map>(
          context: context,
          builder: (c) => SimpleDialog(
            title: const Text('Verfügbare Packs'),
            children: [
              for (final e in entries)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(c, e),
                  child: Text(
                      '${e['name']}${e['count'] != null ? '  (${e['count']} Vokabeln)' : ''}'),
                ),
            ],
          ),
        );
        if (chosen == null) return;
        final packUrl =
            Uri.parse(url).resolve(chosen['url'].toString()).toString();
        store.addPack(Pack.fromJson(await _getJson(packUrl)));
        _snack('"${chosen['name']}" geladen');
      } else {
        store.addPack(Pack.fromJson(j));
        _snack('Pack geladen');
      }
    } catch (e) {
      _snack('Download fehlgeschlagen: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chiron')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: ListTile(
              leading: const Icon(Icons.shuffle, size: 32),
              title: const Text('Gemischt üben'),
              subtitle: const Text('Vorschläge aus allen Packs – fällige zuerst'),
              onTap: () => _practice(store.session(store.allItems)),
            ),
          ),
          const SizedBox(height: 16),
          Text('Meine Packs', style: Theme.of(context).textTheme.titleMedium),
          if (store.packs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Noch keine Packs. Lade eines von der Website oder importiere eine JSON-Datei.'),
            ),
          for (final p in store.packs)
            Card(
              child: ListTile(
                title: Text(p.name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${store.learned(p)} / ${p.words.length} gelernt'),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                        value: store.learned(p) / p.words.length),
                  ],
                ),
                onTap: () => _practice(store.session(
                    [for (final w in p.words) Item(p, w)],
                    n: p.words.length)),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => store.removePack(p),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _download,
                    icon: const Icon(Icons.cloud_download),
                    label: const Text('Von Website'))),
            const SizedBox(width: 12),
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _upload,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Datei hochladen'))),
          ]),
        ),
      ),
    );
  }
}

// ---------- Üben ----------
enum Mode { cards, typing }

enum Dir { esDe, deEs, mixed }

enum Res { exact, accent, wrong }

Mode lastMode = Mode.cards;
Dir lastDir = Dir.esDe;

Future<(Mode, Dir)?> askSettings(BuildContext context) {
  var mode = lastMode, dir = lastDir;
  return showModalBottomSheet<(Mode, Dir)>(
    context: context,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Übungsart', style: Theme.of(c).textTheme.titleMedium),
              const SizedBox(height: 8),
              SegmentedButton<Mode>(
                segments: const [
                  ButtonSegment(
                      value: Mode.cards,
                      icon: Icon(Icons.style),
                      label: Text('Karteikarten')),
                  ButtonSegment(
                      value: Mode.typing,
                      icon: Icon(Icons.keyboard),
                      label: Text('Tippen')),
                ],
                selected: {mode},
                onSelectionChanged: (s) => setS(() => mode = s.first),
              ),
              const SizedBox(height: 16),
              Text('Richtung', style: Theme.of(c).textTheme.titleMedium),
              const SizedBox(height: 8),
              SegmentedButton<Dir>(
                segments: const [
                  ButtonSegment(value: Dir.esDe, label: Text('ES → DE')),
                  ButtonSegment(value: Dir.deEs, label: Text('DE → ES')),
                  ButtonSegment(value: Dir.mixed, label: Text('Gemischt')),
                ],
                selected: {dir},
                onSelectionChanged: (s) => setS(() => dir = s.first),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    lastMode = mode;
                    lastDir = dir;
                    Navigator.pop(c, (mode, dir));
                  },
                  child: const Text('Starten'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _norm(String s, {bool fold = false}) {
  var r = s
      .toLowerCase()
      .replaceAll(RegExp(r'[.!?¡¿]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll('ß', 'ss');
  if (fold) {
    const from = 'áéíóúüñàèçäö';
    const to = 'aeiouunaecao';
    for (var k = 0; k < from.length; k++) {
      r = r.replaceAll(from[k], to[k]);
    }
  }
  return r;
}

/// Vergleicht die Eingabe mit der Lösung. Alternativen mit / ; , sind einzeln erlaubt.
Res grade(String input, String target) {
  final cands = {target, ...target.split(RegExp(r'\s*[/;,]\s*'))}
      .where((s) => s.trim().isNotEmpty);
  final a = _norm(input);
  if (cands.any((c) => _norm(c) == a)) return Res.exact;
  final f = _norm(input, fold: true);
  if (cands.any((c) => _norm(c, fold: true) == f)) return Res.accent;
  return Res.wrong;
}

class PracticePage extends StatefulWidget {
  final List<Item> items;
  final Mode mode;
  final Dir dir;
  const PracticePage(
      {super.key,
      required this.items,
      required this.mode,
      required this.dir});
  @override
  State<PracticePage> createState() => _PracticePageState();
}

class _PracticePageState extends State<PracticePage> {
  int i = 0, correct = 0;
  bool flipped = false, overridden = false;
  Res? result;
  final ctrl = TextEditingController();
  late final List<bool> dirs; // true = Spanisch -> Deutsch

  @override
  void initState() {
    super.initState();
    final r = Random();
    dirs = List.generate(widget.items.length, (_) {
      switch (widget.dir) {
        case Dir.esDe:
          return true;
        case Dir.deEs:
          return false;
        case Dir.mixed:
          return r.nextBool();
      }
    });
  }

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  void _answer(bool ok) {
    store.answer(widget.items[i], ok);
    if (ok) correct++;
    ctrl.clear();
    setState(() {
      i++;
      flipped = false;
      overridden = false;
      result = null;
    });
  }

  void _check(String target) {
    if (ctrl.text.trim().isEmpty) return;
    setState(() => result = grade(ctrl.text, target));
  }

  void _insert(String c) {
    final t = ctrl.text;
    final sel = ctrl.selection;
    final s = sel.isValid ? sel.start : t.length;
    final e = sel.isValid ? sel.end : t.length;
    ctrl.value = TextEditingValue(
      text: t.replaceRange(s, e, c),
      selection: TextSelection.collapsed(offset: s + c.length),
    );
  }

  Widget _question(String hint, String front, {Widget? extra}) {
    final th = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 16),
      child: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(hint, style: th.textTheme.labelMedium),
            const SizedBox(height: 12),
            Text(front,
                textAlign: TextAlign.center,
                style: th.textTheme.headlineMedium),
            if (extra != null) ...[const Divider(height: 40), extra],
          ]),
        ),
      ),
    );
  }

  Widget _cards(String hint, String front, String back) {
    final th = Theme.of(context);
    return Column(children: [
      Expanded(
        child: GestureDetector(
          onTap: () => setState(() => flipped = true),
          child: Center(
            child: SingleChildScrollView(
              child: _question(
                hint,
                front,
                extra: flipped
                    ? Text(back,
                        textAlign: TextAlign.center,
                        style: th.textTheme.headlineMedium
                            ?.copyWith(color: th.colorScheme.primary))
                    : const Text('Tippen zum Aufdecken'),
              ),
            ),
          ),
        ),
      ),
      Row(children: [
        Expanded(
            child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: flipped ? () => _answer(false) : null,
                icon: const Icon(Icons.close),
                label: const Text('Nicht gewusst'))),
        const SizedBox(width: 12),
        Expanded(
            child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: flipped ? () => _answer(true) : null,
                icon: const Icon(Icons.check),
                label: const Text('Gewusst'))),
      ]),
    ]);
  }

  Widget _typing(String hint, String front, String back, bool answerIsEs) {
    final checked = result != null;
    final ok = result != Res.wrong || overridden;
    final color = ok ? Colors.green : Theme.of(context).colorScheme.error;
    return Column(children: [
      Expanded(
        child: SingleChildScrollView(
          child: Column(children: [
            _question(hint, front),
            TextField(
              key: ValueKey(i),
              controller: ctrl,
              autofocus: true,
              readOnly: checked,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                  border: OutlineInputBorder(), labelText: 'Übersetzung'),
              onSubmitted: (_) {
                if (checked) {
                  _answer(ok);
                } else {
                  _check(back);
                }
              },
            ),
            if (answerIsEs && !checked)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 6, children: [
                  for (final c in ['á', 'é', 'í', 'ó', 'ú', 'ü', 'ñ', '¿', '¡'])
                    ActionChip(label: Text(c), onPressed: () => _insert(c)),
                ]),
              ),
            if (checked)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Column(children: [
                  Text(
                    result == Res.exact
                        ? 'Richtig!'
                        : result == Res.accent
                            ? 'Richtig – achte auf die Schreibweise:'
                            : overridden
                                ? 'Als richtig gewertet. Lösung:'
                                : 'Leider falsch. Lösung:',
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                        fontSize: 16),
                  ),
                  if (result != Res.exact)
                    Text(back,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall),
                  if (result == Res.wrong && !overridden)
                    TextButton(
                        onPressed: () => setState(() => overridden = true),
                        child: const Text('Trotzdem richtig')),
                ]),
              ),
          ]),
        ),
      ),
      SizedBox(
        width: double.infinity,
        height: 56,
        child: FilledButton(
          onPressed: checked ? () => _answer(ok) : () => _check(back),
          child: Text(checked ? 'Weiter' : 'Prüfen'),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.items.length;
    if (i >= total) {
      return Scaffold(
        appBar: AppBar(title: const Text('Fertig')),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.emoji_events, size: 72),
            const SizedBox(height: 12),
            Text('$correct von $total gewusst',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 24),
            FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Zurück')),
          ]),
        ),
      );
    }
    final w = widget.items[i].word;
    final esToDe = dirs[i];
    final front = esToDe ? w.es : w.de, back = esToDe ? w.de : w.es;
    final hint = esToDe ? 'Spanisch → Deutsch' : 'Deutsch → Spanisch';
    return Scaffold(
      appBar: AppBar(title: Text('${i + 1} / $total')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(children: [
            LinearProgressIndicator(value: i / total),
            Expanded(
              child: widget.mode == Mode.cards
                  ? _cards(hint, front, back)
                  : _typing(hint, front, back, !esToDe),
            ),
          ]),
        ),
      ),
    );
  }
}
