import { Image } from 'expo-image';
import { useCallback, useEffect, useImperativeHandle, useMemo, useRef, useState } from 'react';
import {
  FlatList,
  Pressable,
  type NativeScrollEvent,
  type NativeSyntheticEvent,
} from 'react-native';

import { comicFileUri } from '@/lib/paths';
import type { PageInfo } from '@/lib/types';

import { prefetchAround, type ReaderHandle } from './PagedReader';

interface Props {
  ref?: React.Ref<ReaderHandle>;
  comicId: string;
  pages: PageInfo[];
  initialPage: number;
  width: number;
  height: number;
  onPageChange: (page: number) => void;
  onToggleUI: () => void;
}

/** Continuous top-to-bottom strip (webtoon style), pages edge to edge. */
export function VerticalReader({
  ref,
  comicId,
  pages,
  initialPage,
  width,
  height,
  onPageChange,
  onToggleUI,
}: Props) {
  const listRef = useRef<FlatList<PageInfo>>(null);
  const n = pages.length;

  const { heights, offsets } = useMemo(() => {
    const hs = pages.map((p) => (p.width > 0 ? (width * p.height) / p.width : width * 1.4));
    const os: number[] = [];
    let acc = 0;
    for (const h of hs) {
      os.push(acc);
      acc += h;
    }
    return { heights: hs, offsets: os };
  }, [pages, width]);

  const [current, setCurrent] = useState(initialPage);
  const currentRef = useRef(initialPage);

  useEffect(() => {
    prefetchAround(comicId, pages, current);
  }, [comicId, pages, current]);

  const commit = useCallback(
    (page: number) => {
      if (page === currentRef.current) return;
      currentRef.current = page;
      setCurrent(page);
      onPageChange(page);
    },
    [onPageChange],
  );

  const goTo = useCallback(
    (page: number, animated = false) => {
      const p = Math.max(0, Math.min(n - 1, page));
      listRef.current?.scrollToOffset({ offset: offsets[p], animated });
      commit(p);
    },
    [n, offsets, commit],
  );

  useImperativeHandle(ref, () => ({ goTo }), [goTo]);

  const onScroll = useCallback(
    (e: NativeSyntheticEvent<NativeScrollEvent>) => {
      // The "current" page is the one under the upper third of the screen.
      const y = e.nativeEvent.contentOffset.y + height / 3;
      let lo = 0;
      let hi = n - 1;
      while (lo < hi) {
        const mid = (lo + hi + 1) >> 1;
        if (offsets[mid] <= y) lo = mid;
        else hi = mid - 1;
      }
      commit(lo);
    },
    [height, n, offsets, commit],
  );

  return (
    <FlatList
      ref={listRef}
      data={pages}
      keyExtractor={(p) => p.file}
      showsVerticalScrollIndicator={false}
      initialScrollIndex={Math.min(initialPage, n - 1)}
      getItemLayout={(_, index) => ({ length: heights[index], offset: offsets[index], index })}
      initialNumToRender={2}
      maxToRenderPerBatch={3}
      windowSize={5}
      scrollEventThrottle={100}
      onScroll={onScroll}
      renderItem={({ item, index }) => (
        <Pressable onPress={onToggleUI} style={{ width, height: heights[index] }}>
          <Image
            source={{ uri: comicFileUri(comicId, item.file) }}
            style={{ width, height: heights[index] }}
            contentFit="fill"
            cachePolicy="memory"
            allowDownscaling
            transition={0}
          />
        </Pressable>
      )}
    />
  );
}
