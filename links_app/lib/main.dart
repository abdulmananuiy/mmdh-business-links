import 'dart:convert';
import 'dart:io' show Platform;

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const linksUrl =
    'https://abdulmananuiy.github.io/mmdh-business-links/links.json';

void main() => runApp(const MmdhLinksApp());

class Lead {
  final String id, name, city, area, phone, link, message;
  final int score;
  Lead.fromJson(Map<String, dynamic> j)
      : id = j['id'] ?? '',
        name = j['name'] ?? '',
        city = j['city'] ?? '',
        area = j['area'] ?? '',
        phone = j['phone'] ?? '',
        link = j['link'] ?? '',
        message = j['message'] ?? '',
        score = (j['score'] ?? 0) as int;
}

class MmdhLinksApp extends StatelessWidget {
  const MmdhLinksApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MMDH Links',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF128C7E),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Lead> all = [];
  Set<String> sent = {};
  List<int> sentTimes = []; // epoch ms, pacing ke liye
  String query = '';
  String cityFilter = 'Sab sheher';
  bool hideSent = true;
  bool loading = true;
  String status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    sent = (prefs.getStringList('sent_ids') ?? []).toSet();
    sentTimes =
        (prefs.getStringList('sent_times') ?? []).map(int.parse).toList();
    // Pehle cache (offline), phir online refresh
    final cached = prefs.getString('links_cache');
    if (cached != null) {
      _apply(cached, 'Offline cache se load hue');
    } else {
      final seed = await rootBundle.loadString('assets/links.json');
      _apply(seed, 'App ke andar wale links');
    }
    setState(() => loading = false);
    await _refresh(silent: true);
  }

  void _apply(String body, String note) {
    try {
      final doc = jsonDecode(body) as Map<String, dynamic>;
      final list = (doc['links'] as List)
          .map((e) => Lead.fromJson(e as Map<String, dynamic>))
          .toList();
      list.sort((a, b) {
        final s = b.score.compareTo(a.score);
        if (s != 0) return s;
        final p = (a.city == 'Phalia' ? 0 : 1)
            .compareTo(b.city == 'Phalia' ? 0 : 1);
        return p != 0 ? p : a.name.compareTo(b.name);
      });
      all = list;
      status = note;
    } catch (_) {
      status = 'Links parhne mein masla';
    }
  }

  Future<void> _refresh({bool silent = false}) async {
    try {
      final r = await http
          .get(Uri.parse(linksUrl))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('links_cache', r.body);
        setState(() => _apply(r.body, 'Online update ho gaya ✅'));
        if (!silent && mounted) _toast('Naye links aa gaye ✅');
      } else if (!silent) {
        _toast('Update nahi hua (${r.statusCode}) — purane links chal rahe hain');
      }
    } catch (_) {
      if (!silent) _toast('Internet nahi hai — offline links chal rahe hain');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  int get sentLastHour {
    final cutoff = DateTime.now().millisecondsSinceEpoch - 3600 * 1000;
    return sentTimes.where((t) => t > cutoff).length;
  }

  int get sentToday {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    return sentTimes.where((t) => t >= start).length;
  }

  Future<void> _openWhatsApp(Lead lead) async {
    if (sentLastHour >= 10) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('⚠️ Restriction ka khatra'),
          content: Text(
              'Pichhle 1 ghante mein $sentLastHour message bhej chuke hain. '
              '10 se zyada bhejne par WhatsApp restrict kar sakta hai. '
              'Thodi der rukna behtar hai. Phir bhi bhejna hai?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Ruk jata hoon')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Phir bhi bhejo')),
          ],
        ),
      );
      if (ok != true) return;
    }
    var opened = false;
    // Pehle WhatsApp Business (com.whatsapp.w4b) mein kholne ki koshish
    if (Platform.isAndroid) {
      try {
        final intent = AndroidIntent(
          action: 'action_view',
          data: lead.link,
          package: 'com.whatsapp.w4b',
        );
        await intent.launch();
        opened = true;
      } catch (_) {
        opened = false;
      }
    }
    if (!opened) {
      opened = await launchUrl(Uri.parse(lead.link),
          mode: LaunchMode.externalApplication);
    }
    if (opened) await _markSent(lead);
  }

  Future<void> _markSent(Lead lead) async {
    sent.add(lead.id);
    sentTimes.add(DateTime.now().millisecondsSinceEpoch);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('sent_ids', sent.toList());
    await prefs.setStringList(
        'sent_times', sentTimes.map((e) => '$e').toList());
    setState(() {});
  }

  List<String> get cities {
    final set = all.map((e) => e.city).toSet().toList()..sort();
    return ['Sab sheher', ...set];
  }

  List<Lead> get visible {
    return all.where((l) {
      if (hideSent && sent.contains(l.id)) return false;
      if (cityFilter != 'Sab sheher' && l.city != cityFilter) return false;
      if (query.isNotEmpty) {
        final q = query.toLowerCase();
        if (!'${l.name} ${l.city} ${l.area} ${l.phone}'
            .toLowerCase()
            .contains(q)) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = all.where((l) => !sent.contains(l.id)).length;
    final list = visible;
    return Scaffold(
      appBar: AppBar(
        title: const Text('MMDH Links'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Naye links lao',
            onPressed: () => _refresh(),
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  color: const Color(0xFF128C7E),
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'Kul links: ${all.length}  •  Baaki: $remaining  •  Bheje: ${sent.length}\n'
                    'Aaj bheje: $sentToday  •  Pichhle ghante: $sentLastHour/10'
                    '${sentLastHour >= 10 ? '  ⚠️ ab ruk jayein, restriction ka khatra hai' : ''}\n'
                    '$status — roz 200 naye links add hote hain',
                    style: const TextStyle(color: Colors.white, height: 1.4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Naam ya sheher search karein…',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => query = v),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: DropdownButton<String>(
                          value: cities.contains(cityFilter)
                              ? cityFilter
                              : 'Sab sheher',
                          isExpanded: true,
                          items: cities
                              .map((c) =>
                                  DropdownMenuItem(value: c, child: Text(c)))
                              .toList(),
                          onChanged: (v) =>
                              setState(() => cityFilter = v ?? 'Sab sheher'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text('Bheje hue chhupao'),
                      Switch(
                        value: hideSent,
                        onChanged: (v) => setState(() => hideSent = v),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => _refresh(),
                    child: list.isEmpty
                        ? ListView(children: const [
                            Padding(
                              padding: EdgeInsets.all(32),
                              child: Text(
                                'Koi link nahi mila.\nNeeche kheench kar refresh karein — roz 200 naye links aate hain.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ])
                        : ListView.builder(
                            itemCount: list.length,
                            itemBuilder: (_, i) {
                              final l = list[i];
                              final isSent = sent.contains(l.id);
                              return Card(
                                margin: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 5),
                                child: ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: isSent
                                        ? Colors.grey
                                        : const Color(0xFF25D366),
                                    child: Text('${l.score}',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold)),
                                  ),
                                  title: Text(l.name,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color:
                                              isSent ? Colors.grey : null)),
                                  subtitle: Text(
                                      '${l.city}${l.area.isNotEmpty ? ' • ${l.area}' : ''}\n+${l.phone}${isSent ? '  •  ✅ Bhej diya' : ''}'),
                                  isThreeLine: true,
                                  trailing: ElevatedButton.icon(
                                    onPressed: () => _openWhatsApp(l),
                                    icon: const Icon(Icons.chat, size: 18),
                                    label: const Text('WhatsApp'),
                                  ),
                                  onLongPress: () async {
                                    if (isSent) {
                                      sent.remove(l.id);
                                      final prefs =
                                          await SharedPreferences.getInstance();
                                      await prefs.setStringList(
                                          'sent_ids', sent.toList());
                                      setState(() {});
                                      _toast('Sent wala nishan hata diya');
                                    } else {
                                      await _markSent(l);
                                      _toast('Bheja hua mark kar diya ✅');
                                    }
                                  },
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
    );
  }
}
