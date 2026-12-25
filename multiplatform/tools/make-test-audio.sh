#!/bin/sh
# Makes the short recordings for the tests of the desktop sound engine: noise with a melody in it,
# whole and cut in two. Needs ffmpeg. The results are in the repository, so tests run without it.
# The files in flac/ are not made here. They were made once from tones and noise, with unusual formats.
set -eu
cd "$(dirname "$0")/../shared/src/desktopTest/resources/audio"
cut=88211
make="ffmpeg -hide_banner -loglevel error -y -bitexact"
$make -f lavfi -i "aevalsrc='0.22*sin(2*PI*(220+30*sin(2*PI*0.7*t))*t)+0.12*sin(2*PI*1310*t+3*sin(2*PI*5*t))|0.2*sin(2*PI*(330+20*sin(2*PI*0.5*t))*t)+0.12*sin(2*PI*2017*t)':s=44100:d=5" \
  -f lavfi -i "anoisesrc=color=pink:amplitude=0.12:seed=7:r=44100:d=5" \
  -filter_complex "[0][1]amix=inputs=2:normalize=0,atrim=end_sample=$((cut * 2))" -c:a flac -sample_fmt s16 whole.flac
$make -i whole.flac -af "atrim=end_sample=$cut" -c:a flac a.flac
$make -i whole.flac -af "atrim=start_sample=$cut,asetpts=PTS-STARTPTS" -c:a flac b.flac
$make -i b.flac -ar 48000 -c:a flac b48.flac
for half in a b; do
  $make -i $half.flac -c:a libmp3lame -b:a 192k $half.mp3
  $make -i $half.flac -c:a aac -b:a 192k $half.m4a
done
# As iTunes writes it: no edit list, only a tag with the silence before and after the song.
$make -i a.flac -c:a aac -b:a 192k -use_editlist 0 tagged.m4a
../../../../../tools/tag-like-itunes.py tagged.m4a 1024 $(( (1024 - (cut + 1024) % 1024) % 1024 )) $cut
ls -l
