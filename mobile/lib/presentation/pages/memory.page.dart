import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/memory.model.dart';
import 'package:immich_mobile/presentation/widgets/images/image_provider.dart';
import 'package:immich_mobile/presentation/widgets/memory/memory_bottom_info.widget.dart';
import 'package:immich_mobile/presentation/widgets/memory/memory_card.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/haptic_feedback.provider.dart';
import 'package:immich_mobile/utils/system_ui.utils.dart';
import 'package:immich_mobile/widgets/memories/memory_epilogue.dart';
import 'package:immich_mobile/widgets/memories/memory_progress_indicator.dart';

@RoutePage()
class MemoryPage extends HookConsumerWidget {
  final List<Memory> memories;
  final int memoryIndex;

  const MemoryPage({required this.memories, required this.memoryIndex, super.key});

  static void setMemory(WidgetRef ref, Memory memory) {
    if (memory.assets.isNotEmpty) {
      ref.read(assetViewerProvider.notifier).setAsset(memory.assets.first);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentMemory = useState(memories[memoryIndex]);
    final currentAssetPage = useState(0);
    final currentMemoryIndex = useState(memoryIndex);
    final assetProgress = useState("${currentAssetPage.value + 1}|${currentMemory.value.assets.length}");
    const bgColor = Colors.black;
    final currentAsset = useState<RemoteAsset?>(null);
    final isTapScrolling = useState(false);

    const nextPageDelta = 1;
    const previousPageDelta = -1;

    final memoryAssetPageControllers = List.generate(memories.length, (i) => usePageController());

    final memoryPageController = usePageController(initialPage: memoryIndex);

    useEffect(() {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive));
      return () {
        unawaited(restoreEdgeToEdge());
      };
    }, const []);

    void unlockTapScrollingFlag() {
      if (context.mounted) {
        isTapScrolling.value = false;
      }
    }

    bool animateToPage(PageController controller, int pageDelta, Curve curve) {
      if (isTapScrolling.value) {
        return false;
      }
      isTapScrolling.value = true;
      unawaited(
        controller
            .animateToPage(
              controller.page!.round() + pageDelta,
              duration: const Duration(milliseconds: 500),
              curve: curve,
            )
            .whenComplete(unlockTapScrollingFlag),
      );
      return true;
    }

    void toNextMemory() {
      animateToPage(memoryPageController, nextPageDelta, Curves.easeIn);
    }

    void toPreviousMemory() {
      if (currentMemoryIndex.value > 0) {
        if (!animateToPage(memoryPageController, previousPageDelta, Curves.easeIn)) {
          return;
        }

        SchedulerBinding.instance.addPostFrameCallback((_) {
          final previousIndex = currentMemoryIndex.value - 1;
          final previousMemoryController = memoryAssetPageControllers[previousIndex];

          if (previousMemoryController.hasClients) {
            previousMemoryController.jumpToPage(memories[previousIndex].assets.length - 1);
          } else {
            SchedulerBinding.instance.addPostFrameCallback((_) {
              if (previousMemoryController.hasClients) {
                previousMemoryController.jumpToPage(memories[previousIndex].assets.length - 1);
              }
            });
          }
        });
      }
    }

    void toNextAsset(int currentAssetIndex) {
      if (currentAssetIndex + 1 < currentMemory.value.assets.length) {
        final PageController controller = memoryAssetPageControllers[currentMemoryIndex.value];

        animateToPage(controller, nextPageDelta, Curves.easeInOut);
      } else {
        toNextMemory();
      }
    }

    void toPreviousAsset(int currentAssetIndex) {
      if (currentAssetIndex > 0) {
        final PageController controller = memoryAssetPageControllers[currentMemoryIndex.value];

        animateToPage(controller, previousPageDelta, Curves.easeInOut);
      } else {
        toPreviousMemory();
      }
    }

    void updateProgressText() {
      assetProgress.value = "${currentAssetPage.value + 1}|${currentMemory.value.assets.length}";
    }

    Future<void> precacheAsset(int index) async {
      if (index < 0) {
        return;
      }

      if (!context.mounted) {
        return;
      }

      late RemoteAsset asset;
      if (index < currentMemory.value.assets.length) {
        asset = currentMemory.value.assets[index];
      } else {
        final currentMemoryIndex = memories.indexOf(currentMemory.value);

        if (currentMemoryIndex == -1) {
          return;
        }

        final nextMemoryIndex = currentMemoryIndex + 1;
        if (nextMemoryIndex >= memories.length) {
          return;
        }

        asset = memories[nextMemoryIndex].assets.first;
      }

      final size = MediaQuery.sizeOf(context);
      await precacheImage(getFullImageProvider(asset, size: Size(size.width, size.height)), context, size: size);
    }

    if (currentAssetPage.value == 0) {
      unawaited(Future.delayed(const Duration(milliseconds: 200)).then((_) => precacheAsset(1)));
    }

    Future<void> onAssetChanged(int otherIndex) async {
      ref.read(hapticFeedbackProvider.notifier).selectionClick();
      currentAssetPage.value = otherIndex;
      updateProgressText();

      final activeMemory = currentMemory.value;

      await Future.delayed(const Duration(milliseconds: 400));

      if (currentMemory.value != activeMemory || !context.mounted) {
        return;
      }

      await precacheAsset(otherIndex + 1);

      if (currentMemory.value != activeMemory || !context.mounted) {
        return;
      }

      final asset = activeMemory.assets[otherIndex];
      currentAsset.value = asset;
      ref.read(assetViewerProvider.notifier).setAsset(asset);
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification notification) {
        if (notification is ScrollUpdateNotification) {
          final isEpiloguePage = (memoryPageController.page?.floor() ?? 0) >= memories.length;

          final offset = notification.metrics.pixels;
          if (isEpiloguePage && (offset > notification.metrics.maxScrollExtent + 150)) {
            unawaited(context.maybePop());
            return true;
          }
        }

        return false;
      },
      child: Scaffold(
        backgroundColor: bgColor,
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: isTapScrolling.value,
            child: PageView.builder(
              physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
              scrollDirection: Axis.vertical,
              controller: memoryPageController,
              onPageChanged: (pageNumber) {
                ref.read(hapticFeedbackProvider.notifier).mediumImpact();
                if (pageNumber < memories.length) {
                  currentMemoryIndex.value = pageNumber;
                  currentMemory.value = memories[pageNumber];

                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    MemoryPage.setMemory(ref, memories[pageNumber]);
                  });

                  if (memories[pageNumber].assets.isNotEmpty) {
                    currentAsset.value = memories[pageNumber].assets.first;
                  }
                }

                currentAssetPage.value = 0;

                updateProgressText();
              },
              itemCount: memories.length + 1,
              itemBuilder: (context, mIndex) {
                if (mIndex == memories.length) {
                  return MemoryEpilogue(
                    onStartOver: () => memoryPageController.animateToPage(
                      0,
                      duration: const Duration(seconds: 1),
                      curve: Curves.easeInOut,
                    ),
                  );
                }

                final assetController = memoryAssetPageControllers[mIndex];
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 24.0, right: 24.0, top: 8.0, bottom: 2.0),
                      child: AnimatedBuilder(
                        animation: assetController,
                        builder: (context, child) {
                          double value = 0.0;
                          if (assetController.hasClients) {
                            value = assetController.page ?? 0;
                          }
                          return MemoryProgressIndicator(
                            ticks: memories[mIndex].assets.length,
                            value: (value + 1) / memories[mIndex].assets.length,
                          );
                        },
                      ),
                    ),
                    Expanded(
                      child: Stack(
                        children: [
                          PageView.builder(
                            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                            controller: assetController,
                            onPageChanged: onAssetChanged,
                            scrollDirection: Axis.horizontal,
                            itemCount: memories[mIndex].assets.length,
                            itemBuilder: (context, index) {
                              final asset = memories[mIndex].assets[index];
                              return Stack(
                                children: [
                                  ColoredBox(
                                    color: Colors.black,
                                    child: MemoryCard(
                                      asset: asset,
                                      memory: memories[mIndex],
                                      showTitle: index == 0,
                                      isCurrent: mIndex == currentMemoryIndex.value && index == currentAssetPage.value,
                                    ),
                                  ),
                                  Positioned.fill(
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.translucent,
                                            onTap: () {
                                              toPreviousAsset(index);
                                            },
                                          ),
                                        ),

                                        Expanded(
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.translucent,
                                            onTap: () {
                                              toNextAsset(index);
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                          Positioned(
                            top: 8,
                            left: 8,
                            child: MaterialButton(
                              minWidth: 0,
                              onPressed: () {
                                unawaited(context.maybePop());
                                unawaited(restoreEdgeToEdge());
                              },
                              shape: const CircleBorder(),
                              color: Colors.white.withValues(alpha: 0.2),
                              elevation: 0,
                              child: const Icon(Icons.close_rounded, color: Colors.white),
                            ),
                          ),
                          if (currentAsset.value != null && currentAsset.value!.isVideo)
                            Positioned(
                              bottom: 24,
                              right: 32,
                              child: Icon(Icons.videocam_outlined, color: Colors.grey[200]),
                            ),
                        ],
                      ),
                    ),
                    AnimatedBuilder(
                      animation: assetController,
                      builder: (context, child) {
                        int assetIndex = 0;
                        if (assetController.hasClients) {
                          assetIndex = (assetController.page ?? 0).round().clamp(0, memories[mIndex].assets.length - 1);
                        }
                        return MemoryBottomInfo(memory: memories[mIndex], asset: memories[mIndex].assets[assetIndex]);
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
