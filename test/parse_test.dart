import 'package:flutter_test/flutter_test.dart';
import 'package:rm_movies/ui/organize.dart';

void main() {
  test('detecta temporada y capítulo', () {
    final a = parseEpisode('/media/peliculas/American_Horror_Story_S02E03_720p (1).mkv');
    expect([a.season, a.episode, a.show], [2, 3, 'American Horror Story']);
    final b = parseEpisode('/media/peliculas/The.Office.s5e12.1080p.mkv');
    expect([b.season, b.episode, b.show], [5, 12, 'The Office']);
    final c = parseEpisode('Friends 3x07 [Latino].mp4');
    expect([c.season, c.episode, c.show], [3, 7, 'Friends']);
    final d = parseEpisode('/media/peliculas/Coraline.2009.1080p.6CH.ValaMovie.mkv');
    expect([d.season, d.episode], [null, null]);
    final e = parseEpisode('American Horror Story - S01E01.mkv');
    expect([e.season, e.episode, e.show], [1, 1, 'American Horror Story']);
  });
}
