import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:sqlite3/wasm.dart';

Future<WasmSqlite3>? _sqlite3;

/// A fresh in-memory database for one demo device, on SQLite compiled to
/// WebAssembly (web/sqlite3.wasm). Each device gets its own, so they share
/// nothing but the server.
Future<QueryExecutor> openDeviceDatabase() async {
  final sqlite3 = await (_sqlite3 ??= _load());
  return WasmDatabase.inMemory(sqlite3);
}

Future<WasmSqlite3> _load() async {
  final sqlite3 = await WasmSqlite3.loadFromUrl(Uri.parse('sqlite3.wasm'));
  // SQLite on the web has no file system of its own: give it one in memory,
  // or opening any database fails with "no such vfs".
  sqlite3.registerVirtualFileSystem(InMemoryFileSystem(), makeDefault: true);
  return sqlite3;
}
