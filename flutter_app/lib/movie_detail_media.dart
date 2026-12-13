import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import 'movie_detail_widgets.dart';

class DetailVideoDialog extends StatefulWidget {
  const DetailVideoDialog({
    super.key,
    required this.videoId,
    required this.uri,
    required this.title,
    required this.openLabel,
    required this.closeLabel,
    required this.errorLabel,
  });
  final String? videoId;
  final Uri uri;
  final String title, openLabel, closeLabel, errorLabel;

  @override
  State<DetailVideoDialog> createState() => _DetailVideoDialogState();
}

class _DetailVideoDialogState extends State<DetailVideoDialog> {
  YoutubePlayerController? player;
  Timer? loadingTimer;
  bool loadingTimedOut = false;
  bool launchFailed = false;

  @override
  void initState() {
    super.initState();
    final supported =
        kIsWeb ||
        {
          TargetPlatform.android,
          TargetPlatform.iOS,
          TargetPlatform.macOS,
        }.contains(defaultTargetPlatform);
    if (widget.videoId case final String id when supported) {
      player = YoutubePlayerController.fromVideoId(
        videoId: id,
        autoPlay: false,
        params: const YoutubePlayerParams(showFullscreenButton: false),
      );
      loadingTimer = Timer(const Duration(seconds: 10), () {
        setState(() => loadingTimedOut = true);
      });
    }
  }

  @override
  void dispose() {
    loadingTimer?.cancel();
    player?.close();
    super.dispose();
  }

  Future<void> openExternal() async {
    var opened = false;
    try {
      opened = await launchUrl(
        widget.uri,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // Keep the dialog open and expose the failure below.
    }
    if (mounted) setState(() => launchFailed = !opened);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    clipBehavior: Clip.antiAlias,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(widget.title),
              trailing: IconButton(
                onPressed: () => Navigator.pop(context),
                tooltip: widget.closeLabel,
                icon: const Icon(LucideIcons.x),
              ),
            ),
            if (player case final controller?)
              YoutubePlayer(
                controller: controller,
                aspectRatio: 16 / 9,
                enableFullScreenOnVerticalDrag: false,
              ),
            if (launchFailed)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(widget.errorLabel),
              ),
            if (player != null)
              YoutubeValueBuilder(
                controller: player!,
                builder: (_, value) =>
                    value.hasError ||
                        (loadingTimedOut &&
                            value.playerState == PlayerState.unknown)
                    ? Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(widget.errorLabel),
                      )
                    : const SizedBox.shrink(),
              ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: TextButton.icon(
                onPressed: openExternal,
                icon: const Icon(LucideIcons.externalLink),
                label: Text(widget.openLabel),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class DetailGallery extends StatefulWidget {
  const DetailGallery({
    super.key,
    required this.images,
    required this.start,
    required this.imageUrl,
    required this.closeLabel,
    required this.backdropLabel,
  });
  final List<Map> images;
  final int start;
  final String? Function(Object?) imageUrl;
  final String closeLabel, backdropLabel;

  @override
  State<DetailGallery> createState() => _DetailGalleryState();
}

class _DetailGalleryState extends State<DetailGallery> {
  late int index = widget.start;
  late final pages = PageController(initialPage: index);

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  void move(int delta) {
    final next = index + delta;
    if (next < 0 || next >= widget.images.length) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(next);
    } else {
      pages.animateToPage(
        next,
        duration: const Duration(milliseconds: 210),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final backdrop = widget.images[index]['backdrop'] == true
        ? widget.imageUrl(widget.images[index]['preview'])
        : null;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => move(1),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: widget.closeLabel,
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(LucideIcons.x, color: colors.onSurface),
                    ),
                    Text(
                      '${index + 1} / ${widget.images.length}',
                      style: TextStyle(color: colors.onSurface),
                    ),
                    const Spacer(),
                    if (backdrop != null)
                      TextButton.icon(
                        onPressed: () => Navigator.pop(context, backdrop),
                        icon: const Icon(LucideIcons.wallpaper),
                        label: Text(widget.backdropLabel),
                      ),
                    const SizedBox(width: 8),
                  ],
                ),
                Expanded(
                  child: Stack(
                    children: [
                      PageView.builder(
                        controller: pages,
                        itemCount: widget.images.length,
                        onPageChanged: (next) => setState(() => index = next),
                        itemBuilder: (_, page) => InteractiveViewer(
                          minScale: 1,
                          maxScale: 4,
                          child: DetailImage(
                            widget.imageUrl(
                              widget.images[page]['full'] ??
                                  widget.images[page]['preview'],
                            ),
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      if (index > 0)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: IconButton.filled(
                            tooltip: MaterialLocalizations.of(context)
                                .previousPageTooltip,
                            onPressed: () => move(-1),
                            icon: const Icon(LucideIcons.chevronLeft),
                          ),
                        ),
                      if (index < widget.images.length - 1)
                        Align(
                          alignment: Alignment.centerRight,
                          child: IconButton.filled(
                            tooltip: MaterialLocalizations.of(context)
                                .nextPageTooltip,
                            onPressed: () => move(1),
                            icon: const Icon(LucideIcons.chevronRight),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
