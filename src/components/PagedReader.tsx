import { Image } from 'expo-image';
import { useCallback, useEffect, useImperativeHandle, useMemo, useRef, useState, type Ref } from 'react';
import { FlatList, type NativeScrollEvent, type NativeSyntheticEvent } from 'react-native';

import { comicFileUri } from '@/lib/paths';
import type { PageInfo } from '@/lib/types';

import { ZoomablePage } from './ZoomablePage';

export interface ReaderHandle {
  goTo: (page: number, animated?: boolean) => void;
}

interface Props {
  ref?: Ref<ReaderHandle>;
  comicId: string;
  pages: PageInfo[];
  direction: 'ltr' | 'rtl';
  initialPage: number;
  width: number;
  height: number;
  onPageChange: (page: number) => void;
  onToggleUI: () => void;
}

/** Prefetch a few neighbours so page turns don't flash. */
export function prefetchAround(comicId: string, pages: PageInfo[], page: number) {
  const uris: string[] = [];
  for (const p of [page + 1, page + 2, page - 1]) {
    if (p >= 0 && p < pages.length) uris.push(comicFileUri(comicId, pages[p].file));
  }
  if (uris.length) void Image.prefetch(uris, 'memory').catch(() => {});
}

/**
 * Horizontal, one-page-at-a-time reader. For right-to-left we reverse the
 * list so swiping right goes forward, like a printed manga.
 */
export function PagedReader({
  ref,
  comicId,
  pages,
  direction,
  initialPage,
  width,
  height,
  onPageChange,
  onToggleUI,
}: Props) {
  const listRef = useRef<FlatList<PageInfo>>(null);
  const n = pages.length;
  const rtl = direction === 'rtl';
  const data = useMemo(() => (rtl ? [...pages].reverse() : pages), [pages, rtl]);
  const toIndex = useCallback((page: number) => (rtl ? n - 1 - page : page), [rtl, n]);
  const toPage = toIndex; // the mapping is its own inverse

  const [current, setCurrent] = useState(initialPage);
  const [zoomed, setZoomed] = useState(false);
  const currentRef = useRef(initialPage);

  const commit = useCallback(
    (page: number) => {
      const p = Math.max(0, Math.min(n - 1, page));
      if (p === currentRef.current) return;
      currentRef.current = p;
      setCurrent(p);
      setZoomed(false);
      onPageChange(p);
    },
    [n, onPageChange],
  );

  useEffect(() => {
    prefetchAround(comicId, pages, current);
  }, [comicId, pages, current]);

  const goTo = useCallback(
    (page: number, animated = true) => {
      const p = Math.max(0, Math.min(n - 1, page));
      listRef.current?.scrollToIndex({ index: toIndex(p), animated });
      commit(p);
    },
    [n, toIndex, commit],
  );

  useImperativeHandle(ref, () => ({ goTo }), [goTo]);

  const onScroll = useCallback(
    (e: NativeSyntheticEvent<NativeScrollEvent>) => {
      const idx = Math.round(e.nativeEvent.contentOffset.x / width);
      commit(toPage(idx));
    },
    [width, toPage, commit],
  );

  const onSingleTap = useCallback(
    (x: number) => {
      // Tap zones: left third / right third move one page in that screen
      // direction (which already accounts for RTL); middle toggles controls.
      if (x < width / 3) {
        const idx = toIndex(currentRef.current) - 1;
        if (idx >= 0) goTo(toPage(idx));
      } else if (x > (width * 2) / 3) {
        const idx = toIndex(currentRef.current) + 1;
        if (idx < n) goTo(toPage(idx));
      } else {
        onToggleUI();
      }
    },
    [width, n, toIndex, toPage, goTo, onToggleUI],
  );

  return (
    <FlatList
      ref={listRef}
      data={data}
      horizontal
      pagingEnabled
      scrollEnabled={!zoomed}
      showsHorizontalScrollIndicator={false}
      keyExtractor={(p) => p.file}
      extraData={current}
      initialScrollIndex={toIndex(initialPage)}
      getItemLayout={(_, index) => ({ length: width, offset: width * index, index })}
      initialNumToRender={1}
      maxToRenderPerBatch={2}
      windowSize={3}
      scrollEventThrottle={64}
      onScroll={onScroll}
      onScrollToIndexFailed={() => {}}
      renderItem={({ item, index }) => (
        <ZoomablePage
          uri={comicFileUri(comicId, item.file)}
          width={width}
          height={height}
          active={toPage(index) === current}
          onSingleTap={onSingleTap}
          onZoomChange={setZoomed}
        />
      )}
    />
  );
}
