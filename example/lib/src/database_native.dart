import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// A fresh in-memory database for one demo device.
Future<QueryExecutor> openDeviceDatabase() async => NativeDatabase.memory();
