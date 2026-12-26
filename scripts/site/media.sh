#!/bin/zsh
# Makes the website's pictures and sounds from:
#   $1/raw/<language>/*.png  what PageChimeUITests/StoreScreenshots.swift took
#   $1/art/en/fox-1.png      the drawn page (scripts/store-screenshots/art.py)
# Needs cwebp and ffmpeg. The two reading screens are the seconds at which the
# thunder and the door had just played; look at reading-*.png after new shots.
set -e
from=$1; root=${0:a:h:h:h}; site=$root/site
typeset -A thunder door
thunder=(en 3 zh-Hans 2 zh-Hant 2 es 2 fr 2 de 2 ja 3 ko 2 pt 2)
door=(en 8 zh-Hans 6 zh-Hant 7 es 9 fr 9 de 7 ja 10 ko 6 pt 7)

for lang in ${(k)thunder}; do
  out=$site/img/${lang:l}; mkdir -p $out
  for pair in reading:reading-$thunder[$lang] door:reading-$door[$lang] home:home pages:pages recap:recap family:family; do
    cwebp -quiet -q 82 -resize 640 1390 $from/raw/$lang/${pair#*:}.png -o $out/${pair%%:*}.webp
  done
done
cwebp -quiet -q 84 -crop 70 70 1100 950 $from/art/en/fox-1.png -o $site/img/fox.webp

# The page to try: one recording of each; rain and fire cut to 12 seconds that loop.
mkdir -p $site/sounds
for id in thunder owl_hoot door_knock door_creak wolf_howl; do
  file=($root/backend/library-dist/sounds/$id.*.m4a); cp $file[1] $site/sounds/$id.m4a
done
for id in rain_light campfire; do
  file=($root/backend/library-dist/sounds/$id.*.m4a)
  ffmpeg -v error -y -i $file[1] -filter_complex "[0]atrim=0:13,asetpts=PTS-STARTPTS,asplit[a][b];[a]atrim=1:13,asetpts=PTS-STARTPTS[body];[b]atrim=0:1,asetpts=PTS-STARTPTS[head];[body][head]acrossfade=d=1:c1=tri:c2=tri" -c:a aac -b:a 96k $site/sounds/$id.m4a
done
du -sh $site/img $site/sounds
