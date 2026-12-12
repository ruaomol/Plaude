#!/usr/bin/env node
// Read authenticated recommendation data through the same neteasecli API
// client and cookie profile used by the installed CLI.  The CLI 3.0 command
// surface does not expose these read-only endpoints yet, so keep this bridge
// deliberately narrow and return the plugin's normal {success, data} shape.
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const packageRoot = process.env.NETEASECLI_ROOT;
const profile = process.env.NETEASECLI_PROFILE || 'default';
const kind = process.argv[2] || '';

function fail(message) {
  process.stdout.write(JSON.stringify({ success: false, error: { message: String(message) } }));
  process.exitCode = 1;
}

if (!packageRoot || !['songs', 'playlists'].includes(kind)) {
  fail('推荐接口参数无效');
} else {
  try {
    const clientModule = await import(pathToFileURL(path.join(packageRoot, 'dist/api/client.js')).href);
    const storageModule = await import(pathToFileURL(path.join(packageRoot, 'dist/auth/storage.js')).href);
    storageModule.setProfile(profile);
    const client = clientModule.getApiClient();
    const endpoint = kind === 'songs'
      ? '/v3/discovery/recommend/songs'
      : '/v1/discovery/recommend/resource';
    const response = await client.request(endpoint, {});

    if (kind === 'songs') {
      const songs = Array.isArray(response?.data?.dailySongs) ? response.data.dailySongs : [];
      const tracks = songs
        .filter((song) => song && song.id != null)
        .map((song) => ({
          id: String(song.id),
          name: String(song.name || '未知歌曲'),
          artist: (song.ar || song.artists || []).map((artist) => artist?.name || '').filter(Boolean).join(' / '),
          album: String(song.al?.name || song.album?.name || ''),
          duration: Number(song.dt || song.duration || 0),
          uri: `netease:track:${song.id}`,
          reason: String(song.reason || song.recommendReason || ''),
        }));
      process.stdout.write(JSON.stringify({ success: true, data: {
        tracks,
        total: tracks.length,
        fromCache: Boolean(response?.data?.fromCache),
      } }));
    } else {
      const playlists = Array.isArray(response?.recommend) ? response.recommend : [];
      process.stdout.write(JSON.stringify({ success: true, data: {
        playlists: playlists
          .filter((playlist) => playlist && playlist.id != null)
          .map((playlist) => ({
            id: String(playlist.id),
            name: String(playlist.name || '未命名歌单'),
            copywriter: String(playlist.copywriter || ''),
            trackCount: Number(playlist.trackCount || 0),
            picUrl: String(playlist.picUrl || ''),
          })),
        total: playlists.length,
      } }));
    }
  } catch (error) {
    fail(error instanceof Error ? error.message : error);
  }
}
