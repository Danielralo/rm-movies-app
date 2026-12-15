import 'dart:async';

import 'package:flutter/material.dart';

import '../api/models.dart';
import 'widgets.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<Item> _results = [];
  bool _loading = false;
  int _seq = 0;

  void _changed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(v));
  }

  Future<void> _search(String v) async {
    final q = v.trim();
    final seq = ++_seq;
    if (q.isEmpty) {
      setState(() => _results = []);
      return;
    }
    setState(() => _loading = true);
    try {
      final r = await apiOf(context).items(
          types: 'Movie,Series,Episode', search: q, sortBy: 'SortName', sortOrder: 'Ascending', limit: 60);
      if (mounted && seq == _seq) setState(() => _results = r.items);
    } catch (_) {
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final cols = (w / 130).floor().clamp(3, 8);
    return SafeArea(
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _q,
            onChanged: _changed,
            textInputAction: TextInputAction.search,
            onSubmitted: _search,
            decoration: InputDecoration(
              hintText: 'Película, serie o episodio…',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _q.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _q.clear();
                        _search('');
                      }),
            ),
          ),
        ),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _results.isEmpty
              ? Center(
                  child: Text(_q.text.isEmpty ? 'Busca en tu biblioteca' : (_loading ? '' : 'Sin resultados'),
                      style: const TextStyle(color: Colors.white38)))
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols, childAspectRatio: 0.52, crossAxisSpacing: 12, mainAxisSpacing: 6),
                  itemCount: _results.length,
                  itemBuilder: (_, i) => PosterCard(_results[i], width: double.infinity),
                ),
        ),
      ]),
    );
  }
}
