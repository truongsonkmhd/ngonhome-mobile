import 'package:flutter/material.dart';

void main() {
  runApp(const NgonHomeApp());
}

/// Khung app rỗng. Router, theme và luồng đăng nhập thêm ở F001.
class NgonHomeApp extends StatelessWidget {
  const NgonHomeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'NGON HOME',
      home: Scaffold(body: Center(child: Text('NGON HOME'))),
    );
  }
}
