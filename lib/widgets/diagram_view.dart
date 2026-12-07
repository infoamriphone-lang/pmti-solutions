import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/lesson.dart';
import '../services/library_service.dart';

class DiagramView extends StatefulWidget {
  const DiagramView({
    super.key,
    required this.asset,
    required this.points,
    this.aspectRatio,
  });
  final LessonAsset asset;
  final List<Json> points;
  final double? aspectRatio;
  @override
  State<DiagramView> createState() => _DiagramViewState();
}

class _DiagramViewState extends State<DiagramView> {
  final _transform = TransformationController();
  bool _bright = false;
  bool _contrast = false;
  bool _showPoints = true;

  void _zoom(double factor) {
    final matrix = _transform.value.clone();
    final next = matrix.getMaxScaleOnAxis() * factor;
    if (next < 1 || next > 12) return;
    _transform.value = matrix..scaleByDouble(factor, factor, 1, 1);
  }

  void _details(Json point) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(str(point, 'label')),
        content: SingleChildScrollView(
          child: Text(
            [
              if (str(point, 'layer').isNotEmpty) "Layer  ${point['layer']}",
              if (str(point, 'diode').isNotEmpty) "Diode  ${point['diode']}",
              if (str(point, 'net').isNotEmpty) "Net  ${point['net']}",
              if (str(point, 'details').isNotEmpty) str(point, 'details'),
            ].join('\n\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.asset.mime == 'image/svg+xml'
        ? SvgPicture.memory(
            widget.asset.bytes,
            fit: widget.aspectRatio == null ? BoxFit.contain : BoxFit.fill,
          )
        : Image.memory(
            widget.asset.bytes,
            fit: widget.aspectRatio == null ? BoxFit.contain : BoxFit.fill,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) =>
                const Center(child: Text('This image could not be decoded.')),
          );
    final contrast = _contrast ? 1.35 : 1.0;
    final shift = (_contrast ? -36.0 : 0.0) + (_bright ? 36.0 : 0.0);
    final filtered = !_bright && !_contrast
        ? image
        : ColorFiltered(
            colorFilter: ColorFilter.matrix([
              contrast,
              0,
              0,
              0,
              shift,
              0,
              contrast,
              0,
              0,
              shift,
              0,
              0,
              contrast,
              0,
              shift,
              0,
              0,
              0,
              1,
              0,
            ]),
            child: image,
          );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () =>
            _zoom(1.25),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () =>
            _zoom(0.8),
        const SingleActivator(
          LogicalKeyboardKey.numpadAdd,
          control: true,
        ): () =>
            _zoom(1.25),
        const SingleActivator(
          LogicalKeyboardKey.numpadSubtract,
          control: true,
        ): () =>
            _zoom(0.8),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: InteractiveViewer(
                  transformationController: _transform,
                  minScale: 1,
                  maxScale: 12,
                  boundaryMargin: const EdgeInsets.all(32),
                  child: Center(
                    child: widget.aspectRatio == null
                        ? filtered
                        : AspectRatio(
                            aspectRatio: widget.aspectRatio!,
                            child: LayoutBuilder(
                              builder: (context, limits) => Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: [
                                  filtered,
                                  if (_showPoints)
                                    for (final point in widget.points)
                                      Positioned(
                                        left:
                                            (point['x'] as num).toDouble() *
                                            limits.maxWidth,
                                        top:
                                            (point['y'] as num).toDouble() *
                                            limits.maxHeight,
                                        child: FractionalTranslation(
                                          translation: const Offset(-0.5, -0.5),
                                          child: SizedBox(
                                            width: 36,
                                            height: 36,
                                            child: IconButton.filled(
                                              tooltip: str(point, 'label'),
                                              onPressed: () => _details(point),
                                              padding: EdgeInsets.zero,
                                              iconSize: 18,
                                              icon: const Icon(Icons.adjust),
                                            ),
                                          ),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Zoom in',
                  onPressed: () => _zoom(1.25),
                  icon: const Icon(Icons.zoom_in),
                ),
                IconButton(
                  tooltip: 'Zoom out',
                  onPressed: () => _zoom(0.8),
                  icon: const Icon(Icons.zoom_out),
                ),
                IconButton(
                  tooltip: 'Reset view',
                  onPressed: () => _transform.value = Matrix4.identity(),
                  icon: const Icon(Icons.fit_screen),
                ),
                IconButton(
                  tooltip: 'Brightness',
                  isSelected: _bright,
                  onPressed: () => setState(() => _bright = !_bright),
                  icon: const Icon(Icons.brightness_6),
                ),
                IconButton(
                  tooltip: 'Contrast',
                  isSelected: _contrast,
                  onPressed: () => setState(() => _contrast = !_contrast),
                  icon: const Icon(Icons.contrast),
                ),
                if (widget.points.isNotEmpty)
                  IconButton(
                    tooltip: 'Toggle pin notes',
                    isSelected: _showPoints,
                    onPressed: () => setState(() => _showPoints = !_showPoints),
                    icon: const Icon(Icons.layers),
                  ),
                if (widget.points.isNotEmpty)
                  PopupMenuButton<Json>(
                    tooltip: 'Find a pin',
                    onSelected: _details,
                    itemBuilder: (_) => [
                      for (final point in widget.points)
                        PopupMenuItem(
                          value: point,
                          child: Text(str(point, 'label')),
                        ),
                    ],
                    icon: const Icon(Icons.list),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
