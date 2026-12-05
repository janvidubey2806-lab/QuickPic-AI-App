import 'dart:io';
import 'package:flutter/material.dart';
import '../../config/env_config.dart';

/// Displays verified local device image files cleanly and safely without network I/O.
class SmartImage extends StatelessWidget {
  final String? source;
  final BoxFit fit;
  final Widget? fallback;
  final int? cacheWidth;

  const SmartImage({
    super.key,
    required this.source,
    this.fit = BoxFit.cover,
    this.fallback,
    this.cacheWidth,
  });

  @override
  Widget build(BuildContext context) {
    final resolved = EnvConfig.resolveLocalPath(source);
    if (resolved.isEmpty) {
      return _defaultFallback(context);
    }

    final file = File(resolved);
    if (!file.existsSync()) {
      return _defaultFallback(context);
    }

    return Image.file(
      file,
      fit: fit,
      cacheWidth: cacheWidth,
      errorBuilder: (_, _, _) => _defaultFallback(context),
    );
  }

  Widget _defaultFallback(BuildContext context) {
    return fallback ??
        Container(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Center(
            child: Icon(Icons.broken_image_outlined, size: 32),
          ),
        );
  }
}
