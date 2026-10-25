import { Image } from 'expo-image';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { comicFileUri } from '@/lib/paths';
import { colors } from '@/lib/theme';
import { progressPercent, type Comic } from '@/lib/types';

interface Props {
  comic: Comic;
  width: number;
  onPress: () => void;
  onLongPress: () => void;
}

export function ComicCard({ comic, width, onPress, onLongPress }: Props) {
  const pct = progressPercent(comic);
  const status =
    comic.lastReadAt == null ? 'New' : pct >= 100 ? 'Finished' : `${pct}%`;
  return (
    <Pressable
      onPress={onPress}
      onLongPress={onLongPress}
      style={({ pressed }) => [styles.card, { width, opacity: pressed ? 0.7 : 1 }]}
      accessibilityRole="button"
      accessibilityLabel={`${comic.title}, ${status}`}>
      <View style={[styles.coverWrap, { height: width * 1.5 }]}>
        <Image
          source={{ uri: comicFileUri(comic.id, comic.cover) }}
          style={StyleSheet.absoluteFill}
          contentFit="cover"
          recyclingKey={comic.id}
          transition={120}
        />
        {comic.lastReadAt != null && (
          <View style={styles.progressTrack}>
            <View style={[styles.progressFill, { width: `${Math.min(pct, 100)}%` }]} />
          </View>
        )}
      </View>
      <Text style={styles.title} numberOfLines={2}>
        {comic.title}
      </Text>
      <Text style={styles.meta}>
        {status} · {comic.pageCount} {comic.pageCount === 1 ? 'page' : 'pages'}
      </Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  card: { marginBottom: 20 },
  coverWrap: {
    borderRadius: 8,
    overflow: 'hidden',
    backgroundColor: colors.surface,
    borderWidth: StyleSheet.hairlineWidth,
    borderColor: colors.border,
  },
  progressTrack: {
    position: 'absolute',
    left: 0,
    right: 0,
    bottom: 0,
    height: 4,
    backgroundColor: 'rgba(0,0,0,0.55)',
  },
  progressFill: { height: 4, backgroundColor: colors.progress },
  title: { color: colors.text, fontSize: 14, fontWeight: '600', marginTop: 8 },
  meta: { color: colors.textDim, fontSize: 12, marginTop: 2 },
});
