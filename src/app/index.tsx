import { Stack, useRouter } from 'expo-router';
import { useCallback, useMemo, useState } from 'react';
import {
  ActionSheetIOS,
  ActivityIndicator,
  Alert,
  FlatList,
  Platform,
  Pressable,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';

import { ComicCard } from '@/components/ComicCard';
import { ImportOverlay } from '@/components/ImportOverlay';
import { pickAndImport, type ImportProgress } from '@/lib/importer';
import { markUnread, removeComic, useLibrary } from '@/lib/library';
import { colors } from '@/lib/theme';
import type { Comic } from '@/lib/types';

const H_PADDING = 16;
const GAP = 14;

export default function LibraryScreen() {
  const router = useRouter();
  const { loaded, comics } = useLibrary();
  const { width } = useWindowDimensions();
  const [progress, setProgress] = useState<ImportProgress | null>(null);

  const columns = Math.max(2, Math.floor((width - H_PADDING * 2 + GAP) / (150 + GAP)));
  const cardWidth = (width - H_PADDING * 2 - GAP * (columns - 1)) / columns;

  const sorted = useMemo(
    () =>
      [...comics].sort(
        (a, b) => Math.max(b.lastReadAt ?? 0, b.addedAt) - Math.max(a.lastReadAt ?? 0, a.addedAt),
      ),
    [comics],
  );

  const onImport = useCallback(async () => {
    if (progress) return;
    try {
      const result = await pickAndImport(setProgress);
      if (result.errors.length > 0) {
        const ok = result.imported.length;
        Alert.alert(
          ok > 0 ? `Imported ${ok}, some files were skipped` : "Couldn't import",
          result.errors.join('\n'),
        );
      }
    } catch (e) {
      Alert.alert("Couldn't import", e instanceof Error ? e.message : String(e));
    } finally {
      setProgress(null);
    }
  }, [progress]);

  const onLongPress = useCallback((comic: Comic) => {
    const confirmDelete = () =>
      Alert.alert('Delete from library?', `"${comic.title}" will be removed from this device.`, [
        { text: 'Cancel', style: 'cancel' },
        { text: 'Delete', style: 'destructive', onPress: () => removeComic(comic.id) },
      ]);
    if (Platform.OS === 'ios') {
      ActionSheetIOS.showActionSheetWithOptions(
        {
          title: comic.title,
          options: ['Mark as unread', 'Delete', 'Cancel'],
          destructiveButtonIndex: 1,
          cancelButtonIndex: 2,
        },
        (i) => {
          if (i === 0) markUnread(comic.id);
          if (i === 1) confirmDelete();
        },
      );
    } else {
      Alert.alert(comic.title, undefined, [
        { text: 'Mark as unread', onPress: () => markUnread(comic.id) },
        { text: 'Delete', style: 'destructive', onPress: confirmDelete },
        { text: 'Cancel', style: 'cancel' },
      ]);
    }
  }, []);

  return (
    <View style={styles.screen}>
      <Stack.Screen
        options={{
          headerLeft: () => (
            <Pressable
              onPress={() => router.push('/credits')}
              hitSlop={12}
              accessibilityRole="button"
              accessibilityLabel="Credits and licenses"
              style={styles.infoButton}>
              <Text style={styles.infoButtonText}>i</Text>
            </Pressable>
          ),
          headerRight: () => (
            <Pressable onPress={onImport} hitSlop={12} accessibilityLabel="Import comics">
              <Text style={styles.headerButton}>Add</Text>
            </Pressable>
          ),
        }}
      />
      {!loaded ? (
        <ActivityIndicator style={{ marginTop: 40 }} color={colors.textDim} />
      ) : sorted.length === 0 ? (
        <View style={styles.empty}>
          <Text style={styles.emptyTitle}>Your library is empty</Text>
          <Text style={styles.emptyBody}>
            Reader doesn&apos;t come with any comics. Add your own CBZ/ZIP files or a set of images from
            the Files app or iCloud Drive. Everything stays on this device.
          </Text>
          <Pressable
            onPress={onImport}
            style={({ pressed }) => [styles.button, pressed && { opacity: 0.7 }]}>
            <Text style={styles.buttonText}>Add comics</Text>
          </Pressable>
        </View>
      ) : (
        <FlatList
          key={columns}
          data={sorted}
          numColumns={columns}
          keyExtractor={(c) => c.id}
          contentInsetAdjustmentBehavior="automatic"
          contentContainerStyle={{ paddingHorizontal: H_PADDING, paddingTop: 12, paddingBottom: 40 }}
          columnWrapperStyle={{ gap: GAP }}
          renderItem={({ item }) => (
            <ComicCard
              comic={item}
              width={cardWidth}
              onPress={() => router.push({ pathname: '/reader/[id]', params: { id: item.id } })}
              onLongPress={() => onLongPress(item)}
            />
          )}
        />
      )}
      <ImportOverlay progress={progress} />
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: colors.bg },
  infoButton: {
    width: 24,
    height: 24,
    borderRadius: 12,
    borderWidth: 1.5,
    borderColor: colors.text,
    alignItems: 'center',
    justifyContent: 'center',
  },
  infoButtonText: { color: colors.text, fontSize: 14, fontWeight: '700', fontStyle: 'italic' },
  headerButton: { color: colors.text, fontSize: 17, fontWeight: '600', paddingHorizontal: 4 },
  empty: { flex: 1, alignItems: 'center', justifyContent: 'center', padding: 32, gap: 12 },
  emptyTitle: { color: colors.text, fontSize: 20, fontWeight: '700' },
  emptyBody: { color: colors.textDim, fontSize: 15, textAlign: 'center', lineHeight: 21 },
  button: {
    marginTop: 8,
    backgroundColor: colors.accent,
    paddingHorizontal: 22,
    paddingVertical: 12,
    borderRadius: 22,
  },
  buttonText: { color: colors.bg, fontSize: 16, fontWeight: '600' },
});
