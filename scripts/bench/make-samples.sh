#!/bin/bash
# 生成测速样片：同一段 10 分钟 1080p 画面，做成各种容器 / 编码。用法：make-samples.sh <输出目录> [片源.mkv]
# 片源：给一段现成的 H.264 + AAC 影片（取前 10 分钟，原样拷贝）最接近真实；不给就用合成画面（测试图 + 噪点，生成很慢）。
# H.264 的几个文件是同一条流换容器，差别只在容器。
set -euo pipefail
out="$1"; mkdir -p "$out"; cd "$out"
D=600
ff() { ffmpeg -y -v error -nostdin "$@"; }
src="${2:-}"
# 画面左上角烙一条「时间码」：10 个 32x32 的方块，用黑白表示当前是第几秒（二进制，低位在左）。
# 测 VLC 的跳转延迟时靠它认出「新位置的第一帧」（libvlc 不告诉我们每一帧的时间）。
marks="drawbox=x=0:y=0:w=320:h=32:color=black:t=fill"
for i in 0 1 2 3 4 5 6 7 8 9; do marks="$marks,drawbox=x=$((i*32)):y=0:w=32:h=32:color=white:t=fill:enable='eq(mod(floor(t/$((1<<i))),2),1)'"; done
enc=(-c:v libx264 -preset veryfast -b:v 6M -maxrate 9M -bufsize 12M -g 250 -pix_fmt yuv420p -c:a aac -b:a 160k -ac 2)
if [ ! -f master.mkv ]; then
  if [ -n "$src" ]; then ff -i "$src" -t $D -map 0:v:0 -map 0:a:0 -vf "scale=1920:1080,fps=30,$marks" "${enc[@]}" master.mkv
  else ff -f lavfi -i "testsrc2=s=1920x1080:r=30,noise=alls=12:allf=t" -f lavfi -i "sine=f=440:r=48000" -t $D -vf "$marks" "${enc[@]}" master.mkv; fi
fi
[ -f h264-faststart.mp4 ] || ff -i master.mkv -c copy -movflags +faststart h264-faststart.mp4
[ -f h264-moov-end.mp4 ]  || ff -i master.mkv -c copy h264-moov-end.mp4
[ -f h264-mkv.mkv ]       || ff -i master.mkv -c copy h264-mkv.mkv
[ -f h264-ts.ts ]         || ff -i master.mkv -c copy -f mpegts h264-ts.ts
[ -f hevc.mkv ]           || ff -i master.mkv -c:v libx265 -preset ultrafast -b:v 4M -x265-params log-level=error -c:a copy hevc.mkv
[ -f av1.mp4 ]            || ff -i master.mkv -c:v libsvtav1 -preset 12 -b:v 3M -svtav1-params lp=6 -c:a copy -movflags +faststart av1.mp4
[ -f vp9.webm ]           || ff -i master.mkv -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -row-mt 1 -b:v 4M -c:a libopus -b:a 128k vp9.webm
[ -f mpeg4.avi ]          || ff -i master.mkv -c:v mpeg4 -vtag XVID -b:v 6M -g 250 -c:a libmp3lame -b:a 160k mpeg4.avi
[ -f mpeg2.mpg ]          || ff -i master.mkv -c:v mpeg2video -b:v 8M -g 15 -c:a mp2 -b:a 192k -f vob mpeg2.mpg
[ -f wmv2.wmv ]           || ff -i master.mkv -c:v wmv2 -b:v 6M -g 250 -c:a wmav2 -b:a 160k wmv2.wmv
rm -f master.mkv
ls -la
