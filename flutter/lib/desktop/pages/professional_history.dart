import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

Future<Directory> _historyDirectory() async {
  final appDirectory = await getApplicationSupportDirectory();
  return Directory(
      '${appDirectory.path}${Platform.pathSeparator}mydesk-history');
}

Future<void> recordProfessionalConnection(String peerId,
    {required bool incoming}) async {
  final time = DateTime.now().toUtc();
  final directory = await _historyDirectory();
  await directory.create(recursive: true);
  final file =
      File('${directory.path}${Platform.pathSeparator}connections.jsonl');
  await file.writeAsString(
      '${jsonEncode({
            'peer': peerId,
            'direction': incoming ? 'Incoming' : 'Outgoing',
            'time': time.toIso8601String(),
          })}\n',
      mode: FileMode.append,
      flush: true);
}

Future<List<Map<String, dynamic>>> _loadHistory() async {
  final directory = await _historyDirectory();
  final file =
      File('${directory.path}${Platform.pathSeparator}connections.jsonl');
  if (!await file.exists()) return [];
  final entries = <Map<String, dynamic>>[];
  await for (final line in file
      .openRead()
      .transform(utf8.decoder)
      .transform(const LineSplitter())) {
    try {
      final entry = jsonDecode(line);
      if (entry is Map<String, dynamic>) entries.add(entry);
    } on FormatException {
      // A read can overlap an append and see an incomplete final record.
    }
    if (entries.length > 100) entries.removeAt(0);
  }
  return entries.reversed.toList();
}

Future<void> showProfessionalHistory(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Connection history'),
      content: SizedBox(
        width: 420,
        height: 320,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _loadHistory(),
          builder: (context, snapshot) {
            if (snapshot.hasError) return const Text('Unable to load history.');
            if (!snapshot.hasData)
              return const Center(child: CircularProgressIndicator());
            final entries = snapshot.data!;
            if (entries.isEmpty) return const Text('No connections recorded.');
            return ListView.builder(
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[index];
                return ListTile(
                  title: Text(entry['peer'].toString()),
                  subtitle: Text("${entry['direction']} · ${entry['time']}"),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close')),
      ],
    ),
  );
}
