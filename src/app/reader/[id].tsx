import { useLocalSearchParams, useRouter } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { useCallback, useEffect, useRef, useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, useWindowDimensions, View } from 'react-native';

import { PagedReader, type ReaderHandle } from '@/components/PagedReader';
import { ReaderOverlay } from '@/components/ReaderOverlay';
import { VerticalReader } from '@/components/VerticalReader';
import { flush, readManifest, saveProgress, setMode, useComic } from '@/lib/library';
import { colors } from '@/lib/theme';
import type { PageInfo, ReadingMode } from '@/lib/types';

export default function ReaderScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const router = useRouter();
  const comic = useComic(id);
  const { width, height } = useWindowDimensions();

  const [pages, setPages] = useState<PageInfo[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [uiVisible, setUiVisible] = useState(false);
  // Start where the reader left off; clamp in case the manifest changed.
  const [page, setPage] = useState(() => comic?.lastPage ?? 0);
  const readerRef = useRef<ReaderHandle>(null);

  useEffect(() => {
    if (!id) return;
    readManifest(id)
      .then(setPages)
      .catch(() => setError("This comic's files are missing. Try deleting and re-importing it."));
  }, [id]);

  // Persist progress when leaving the reader.
  useEffect(() => () => void flush(), []);

  const onPageChange = useCallback(
    (p: number) => {
      setPage(p);
      if (id) saveProgress(id, p);
    },
    [id],
  );

  // Record that the comic was opened even if no page is turned.
  useEffect(() => {
    if (id && pages) saveProgress(id, Math.min(page, pages.length - 1));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id, pages]);

  const toggleUI = useCallback(() => setUiVisible((v) => !v), []);
  const onBack = useCallback(() => (router.canGoBack() ? router.back() : router.replace('/')), [router]);
  const onModeChange = useCallback(
    (m: ReadingMode) => {
      if (id) setMode(id, m);
    },
    [id],
  );

  if (!comic || error) {
    return (
      <View style={styles.center}>
        <Text style={styles.message}>{error ?? 'Comic not found.'}</Text>
        <Pressable onPress={onBack} style={{ marginTop: 16 }}>
          <Text style={styles.link}>Back to library</Text>
        </Pressable>
      </View>
    );
  }

  if (!pages) {
    return (
      <View style={styles.center}>
        <ActivityIndicator color={colors.textDim} />
      </View>
    );
  }

  const start = Math.max(0, Math.min(page, pages.length - 1));
  const common = {
    ref: readerRef,
    comicId: comic.id,
    pages,
    initialPage: start,
    width,
    height,
    onPageChange,
    onToggleUI: toggleUI,
  };

  return (
    <View style={styles.screen}>
      <StatusBar hidden={!uiVisible} style="light" animated />
      {comic.mode === 'vertical' ? (
        <VerticalReader key={`v-${width}`} {...common} />
      ) : (
        // Remount when the direction or screen size changes so paging offsets stay exact.
        <PagedReader key={`${comic.mode}-${width}-${height}`} direction={comic.mode} {...common} />
      )}
      <ReaderOverlay
        visible={uiVisible}
        title={comic.title}
        page={start}
        pageCount={pages.length}
        mode={comic.mode}
        onBack={onBack}
        onSeek={(p) => readerRef.current?.goTo(p, false)}
        onModeChange={onModeChange}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: '#000' },
  center: { flex: 1, alignItems: 'center', justifyContent: 'center', backgroundColor: colors.bg, padding: 24 },
  message: { color: colors.textDim, fontSize: 15, textAlign: 'center' },
  link: { color: colors.text, fontSize: 16, fontWeight: '600' },
});
