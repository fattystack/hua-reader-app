import { Image } from 'expo-image';
import { memo, useCallback, useEffect, useRef } from 'react';
import {
  Platform,
  ScrollView,
  StyleSheet,
  View,
  type NativeScrollEvent,
  type NativeSyntheticEvent,
} from 'react-native';
import { GestureDetector, useExclusiveGestures, useTapGesture } from 'react-native-gesture-handler';

interface Props {
  uri: string;
  width: number;
  height: number;
  /** Whether this page is the one on screen; inactive pages snap back to 1x. */
  active: boolean;
  onSingleTap: (x: number) => void;
  onZoomChange: (zoomed: boolean) => void;
}

const MAX_ZOOM = 4;
const DOUBLE_TAP_ZOOM = 2.5;

/**
 * One page in paged mode. Pinch-zoom/pan uses the native iOS UIScrollView
 * zoom (smooth and works in Expo Go). Double-tap zooms in/out, single tap is
 * reported back with its x position so the reader can apply tap zones.
 */
function ZoomablePageInner({ uri, width, height, active, onSingleTap, onZoomChange }: Props) {
  const scrollRef = useRef<React.ComponentRef<typeof ScrollView>>(null);
  const zoomed = useRef(false);

  const zoomTo = useCallback(
    (rect: { x: number; y: number; width: number; height: number }, animated = true) => {
      scrollRef.current?.scrollResponderZoomTo({ ...rect, animated });
    },
    [],
  );

  const reset = useCallback(
    (animated: boolean) => zoomTo({ x: 0, y: 0, width, height }, animated),
    [zoomTo, width, height],
  );

  useEffect(() => {
    if (!active && zoomed.current) {
      reset(false);
      zoomed.current = false;
    }
  }, [active, reset]);

  const onScroll = useCallback(
    (e: NativeSyntheticEvent<NativeScrollEvent>) => {
      const isZoomed = (e.nativeEvent.zoomScale ?? 1) > 1.01;
      if (isZoomed !== zoomed.current) {
        zoomed.current = isZoomed;
        onZoomChange(isZoomed);
      }
    },
    [onZoomChange],
  );

  const doubleTap = useTapGesture({
    numberOfTaps: 2,
    maxDelay: 250,
    runOnJS: true,
    onActivate: (e) => {
      if (zoomed.current) {
        reset(true);
      } else {
        // Tap coordinates are in the zoomed content's space, which at 1x is the screen.
        const w = width / DOUBLE_TAP_ZOOM;
        const h = height / DOUBLE_TAP_ZOOM;
        zoomTo({ x: e.x - w / 2, y: e.y - h / 2, width: w, height: h });
      }
    },
  });
  const singleTap = useTapGesture({
    runOnJS: true,
    onActivate: (e) => onSingleTap(e.absoluteX),
  });
  const taps = useExclusiveGestures(doubleTap, singleTap);

  return (
    <View style={{ width, height }}>
      <ScrollView
        ref={scrollRef}
        style={{ width, height }}
        contentContainerStyle={{ width, height }}
        maximumZoomScale={Platform.OS === 'ios' ? MAX_ZOOM : 1}
        minimumZoomScale={1}
        bouncesZoom
        centerContent
        showsHorizontalScrollIndicator={false}
        showsVerticalScrollIndicator={false}
        scrollEventThrottle={32}
        onScroll={onScroll}>
        <GestureDetector gesture={taps}>
          <View collapsable={false} style={{ width, height }}>
            <Image
              source={{ uri }}
              style={StyleSheet.absoluteFill}
              contentFit="contain"
              cachePolicy="memory"
              allowDownscaling
              transition={0}
            />
          </View>
        </GestureDetector>
      </ScrollView>
    </View>
  );
}

export const ZoomablePage = memo(ZoomablePageInner);
