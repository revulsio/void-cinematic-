import 'language.dart';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:video_player/video_player.dart';

import 'brand.dart';

class TrailerPlayer extends StatefulWidget {
  const TrailerPlayer({super.key, required this.title, required this.url});
  final String title;
  final String url;

  @override
  State<TrailerPlayer> createState() => _TrailerPlayerState();
}

class _TrailerPlayerState extends State<TrailerPlayer> {
  late final controller = VideoPlayerController.networkUrl(
    Uri.parse(widget.url),
  );
  late Future<void> ready = controller.initialize();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        '${widget.title} — ${tr('Трейлер')}',
        style: cinemaText(
          FontWeight.w900,
          Theme.of(context).textTheme.titleLarge,
        ),
      ),
    ),
    body: Center(
      child: FutureBuilder(
        future: ready,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return CircularProgressIndicator();
          }
          if (snapshot.hasError) {
            return Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                tr(
                  'Бичлэгийг нээж чадсангүй. Холбоос болон төхөөрөмжийн дэмжлэгийг шалгана уу.',
                ),
              ),
            );
          }
          return ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 960),
            child: ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, video, _) {
                if (video.hasError) {
                  return Text(tr('Бичлэг тоглуулахад алдаа гарлаа.'));
                }
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AspectRatio(
                        aspectRatio: video.aspectRatio,
                        child: VideoPlayer(controller),
                      ),
                      VideoProgressIndicator(
                        controller,
                        allowScrubbing: true,
                        padding: EdgeInsets.all(16),
                      ),
                      IconButton.filled(
                        tooltip: video.isPlaying
                            ? tr('Түр зогсоох')
                            : tr('Тоглуулах'),
                        icon: Icon(
                          video.isPlaying ? LucideIcons.pause : LucideIcons.play,
                        ),
                        onPressed: () async {
                          if (video.isPlaying) {
                            await controller.pause();
                          } else {
                            if (video.isCompleted) {
                              await controller.seekTo(Duration.zero);
                            }
                            await controller.play();
                          }
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    ),
  );
}
