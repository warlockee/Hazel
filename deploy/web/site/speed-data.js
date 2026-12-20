// 由 scripts/bench/speedpage.py 从 scripts/bench/results-*.json 生成，不要手改。
export default {
 "date": "2026-12-20",
 "versions": {
  "vlc": "3.0.24",
  "mpv": "0.40.0",
  "ffmpeg": "7.1",
  "jellyfin": "12.4.0"
 },
 "nets": {
  "wan": {
   "rtt": 60,
   "mbit": 20
  },
  "far": {
   "rtt": 200,
   "mbit": 10
  }
 },
 "files": [
  "h264-faststart.mp4",
  "h264-moov-end.mp4",
  "h264-mkv.mkv",
  "hevc.mkv",
  "av1.mp4",
  "vp9.webm",
  "h264-ts.ts",
  "mpeg4.avi",
  "mpeg2.mpg",
  "wmv2.wmv"
 ],
 "paths": [
  "app-file",
  "app",
  "app-pre",
  "app-tun",
  "app-pre-tun"
 ],
 "runs": {
  "first": "results-2026-12-20.json",
  "resume": "results-2026-12-20-resume.json",
  "lan": "results-2026-12-20-lan.json"
 },
 "cells": {
  "wan": {
   "first": {
    "rows": {
     "h264-faststart.mp4": {
      "rival": 0.77,
      "by": "mpv-lowlat-file",
      "app-file": 0.71,
      "app": 0.3,
      "app-pre": 0.06,
      "app-tun": 0.27,
      "app-pre-tun": 0.06
     },
     "h264-moov-end.mp4": {
      "rival": 1.2,
      "by": "mpv-lowlat-file",
      "app-file": 0.66,
      "app": 0.3,
      "app-pre": 0.06,
      "app-tun": 0.27,
      "app-pre-tun": 0.06
     },
     "h264-mkv.mkv": {
      "rival": 0.47,
      "by": "mpv-lowlat-file",
      "app-file": 0.36,
      "app": 0.3,
      "app-pre": 0.06,
      "app-tun": 0.27,
      "app-pre-tun": 0.06
     },
     "hevc.mkv": {
      "rival": 0.27,
      "by": "mpv-lowlat-file",
      "app-file": 0.17,
      "app": 0.11,
      "app-pre": 0.03,
      "app-tun": 0.11,
      "app-pre-tun": 0.03
     },
     "av1.mp4": {
      "rival": 0.87,
      "by": "mpv-lowlat-file",
      "app-file": 0.78,
      "app": 0.31,
      "app-pre": 0.05,
      "app-tun": 0.28,
      "app-pre-tun": 0.05
     },
     "vp9.webm": {
      "rival": 0.52,
      "by": "mpv-lowlat-file",
      "app-file": 0.4,
      "app": 0.38,
      "app-pre": 0.06,
      "app-tun": 0.29,
      "app-pre-tun": 0.06
     },
     "h264-ts.ts": {
      "rival": 0.48,
      "by": "vlc-c300-file",
      "app-file": 0.41,
      "app": 0.3,
      "app-pre": 0.06,
      "app-tun": 0.27,
      "app-pre-tun": 0.08
     },
     "mpeg4.avi": {
      "rival": 1.24,
      "by": "vlc-fast-file",
      "app-file": 0.93,
      "app": 0.36,
      "app-pre": 0.06,
      "app-tun": 0.33,
      "app-pre-tun": 0.06
     },
     "mpeg2.mpg": {
      "rival": 1.06,
      "by": "vlc-fast-file",
      "app-file": 0.56,
      "app": 0.33,
      "app-pre": 0.06,
      "app-tun": 0.31,
      "app-pre-tun": 0.05
     },
     "wmv2.wmv": {
      "rival": 0.75,
      "by": "hazel-file",
      "app-file": 0.68,
      "app": 0.34,
      "app-pre": 0.06,
      "app-tun": 0.32,
      "app-pre-tun": 0.05
     }
    },
    "mid": {
     "rival": 0.76,
     "app-file": 0.61,
     "app": 0.3,
     "app-pre": 0.06,
     "app-tun": 0.28,
     "app-pre-tun": 0.06
    },
    "gain": {
     "app-file": {
      "min": 1.1,
      "mid": 1.3
     },
     "app": {
      "min": 1.4,
      "mid": 2.5
     },
     "app-pre": {
      "min": 7.6,
      "mid": 13.3
     },
     "app-tun": {
      "min": 1.8,
      "mid": 2.7
     },
     "app-pre-tun": {
      "min": 6.3,
      "mid": 13.7
     }
    }
   },
   "seek": {
    "rows": {
     "h264-faststart.mp4": {
      "rival": 0.62,
      "by": "vlc-c100-file",
      "app-file": 0.23,
      "app": 0.24,
      "app-pre": 0.23,
      "app-tun": 0.23,
      "app-pre-tun": 0.23
     },
     "h264-moov-end.mp4": {
      "rival": 0.62,
      "by": "mpv-lowlat-file",
      "app-file": 0.23,
      "app": 0.24,
      "app-pre": 0.24,
      "app-tun": 0.23,
      "app-pre-tun": 0.23
     },
     "h264-mkv.mkv": {
      "rival": 0.67,
      "by": "mpv-lowlat-file",
      "app-file": 0.23,
      "app": 0.24,
      "app-pre": 0.24,
      "app-tun": 0.24,
      "app-pre-tun": 0.23
     },
     "hevc.mkv": {
      "rival": 0.61,
      "by": "mpv-lowlat-file",
      "app-file": 0.18,
      "app": 0.18,
      "app-pre": 0.18,
      "app-tun": 0.18,
      "app-pre-tun": 0.18
     },
     "av1.mp4": {
      "rival": 0.64,
      "by": "vlc-c100-file",
      "app-file": 0.29,
      "app": 0.21,
      "app-pre": 0.22,
      "app-tun": 0.21,
      "app-pre-tun": 0.21
     },
     "vp9.webm": {
      "rival": 0.67,
      "by": "hazel-file",
      "app-file": 0.22,
      "app": 0.31,
      "app-pre": 0.3,
      "app-tun": 0.29,
      "app-pre-tun": 0.29
     },
     "h264-ts.ts": {
      "rival": 2.63,
      "by": "hazel-file",
      "app-file": 1.36,
      "app": 0.24,
      "app-pre": 0.24,
      "app-tun": 0.23,
      "app-pre-tun": 0.23
     },
     "mpeg4.avi": {
      "rival": 0.57,
      "by": "mpv-lowlat-file",
      "app-file": 0.17,
      "app": 0.22,
      "app-pre": 0.22,
      "app-tun": 0.22,
      "app-pre-tun": 0.22
     },
     "mpeg2.mpg": {
      "rival": 0.83,
      "by": "vlc-c100-file",
      "app-file": 0.53,
      "app": 0.26,
      "app-pre": 0.25,
      "app-tun": 0.24,
      "app-pre-tun": 0.24
     },
     "wmv2.wmv": {
      "rival": 0.65,
      "by": "mpv-fast-file",
      "app-file": 0.22,
      "app": 0.21,
      "app-pre": 0.2,
      "app-tun": 0.21,
      "app-pre-tun": 0.21
     }
    },
    "mid": {
     "rival": 0.65,
     "app-file": 0.23,
     "app": 0.24,
     "app-pre": 0.24,
     "app-tun": 0.23,
     "app-pre-tun": 0.23
    },
    "gain": {
     "app-file": {
      "min": 1.6,
      "mid": 2.8
     },
     "app": {
      "min": 2.2,
      "mid": 2.9
     },
     "app-pre": {
      "min": 2.2,
      "mid": 2.9
     },
     "app-tun": {
      "min": 2.3,
      "mid": 3.0
     },
     "app-pre-tun": {
      "min": 2.3,
      "mid": 3.0
     }
    }
   },
   "resume": {
    "rows": {
     "h264-faststart.mp4": {
      "rival": 1.04,
      "by": "mpv-lowlat-file",
      "app-file": 0.7,
      "app": 0.42,
      "app-pre": 0.06,
      "app-tun": 0.39,
      "app-pre-tun": 0.07
     },
     "h264-moov-end.mp4": {
      "rival": 1.15,
      "by": "mpv-lowlat-file",
      "app-file": 0.75,
      "app": 0.42,
      "app-pre": 0.06,
      "app-tun": 0.39,
      "app-pre-tun": 0.06
     },
     "h264-mkv.mkv": {
      "rival": 1.0,
      "by": "mpv-lowlat-file",
      "app-file": 0.54,
      "app": 0.46,
      "app-pre": 0.06,
      "app-tun": 0.54,
      "app-pre-tun": 0.06
     },
     "hevc.mkv": {
      "rival": 0.73,
      "by": "mpv-lowlat-file",
      "app-file": 0.39,
      "app": 0.33,
      "app-pre": 0.05,
      "app-tun": 0.34,
      "app-pre-tun": 0.04
     },
     "av1.mp4": {
      "rival": 0.99,
      "by": "mpv-lowlat-file",
      "app-file": 0.68,
      "app": 0.39,
      "app-pre": 0.05,
      "app-tun": 0.4,
      "app-pre-tun": 0.05
     },
     "vp9.webm": {
      "rival": 1.04,
      "by": "hazel-file",
      "app-file": 0.5,
      "app": 0.48,
      "app-pre": 0.06,
      "app-tun": 0.49,
      "app-pre-tun": 0.06
     },
     "h264-ts.ts": {
      "rival": 4.74,
      "by": "hazel-file",
      "app-file": 2.16,
      "app": 0.42,
      "app-pre": 0.06,
      "app-tun": 0.43,
      "app-pre-tun": 0.06
     },
     "mpeg4.avi": {
      "rival": 1.46,
      "by": "mpv-lowlat-file",
      "app-file": 0.71,
      "app": 0.41,
      "app-pre": 0.06,
      "app-tun": 0.47,
      "app-pre-tun": 0.05
     },
     "mpeg2.mpg": {
      "rival": 1.24,
      "by": "vlc-fast-file",
      "app-file": 0.85,
      "app": 0.43,
      "app-pre": 0.05,
      "app-tun": 0.47,
      "app-pre-tun": 0.05
     },
     "wmv2.wmv": {
      "rival": 0.77,
      "by": "mpv-lowlat-file",
      "app-file": 0.56,
      "app": 0.39,
      "app-pre": 0.06,
      "app-tun": 0.44,
      "app-pre-tun": 0.05
     }
    },
    "mid": {
     "rival": 1.04,
     "app-file": 0.69,
     "app": 0.42,
     "app-pre": 0.06,
     "app-tun": 0.44,
     "app-pre-tun": 0.05
    },
    "gain": {
     "app-file": {
      "min": 1.4,
      "mid": 1.7
     },
     "app": {
      "min": 1.9,
      "mid": 2.5
     },
     "app-pre": {
      "min": 13.9,
      "mid": 18.0
     },
     "app-tun": {
      "min": 1.7,
      "mid": 2.6
     },
     "app-pre-tun": {
      "min": 15.0,
      "mid": 18.9
     }
    }
   }
  },
  "far": {
   "first": {
    "rows": {
     "h264-faststart.mp4": {
      "rival": 2.03,
      "by": "mpv-lowlat-file",
      "app-file": 1.56,
      "app": 0.76,
      "app-pre": 0.06,
      "app-tun": 0.61,
      "app-pre-tun": 0.06
     },
     "h264-moov-end.mp4": {
      "rival": 3.53,
      "by": "mpv-lowlat-file",
      "app-file": 1.6,
      "app": 0.75,
      "app-pre": 0.06,
      "app-tun": 0.61,
      "app-pre-tun": 0.06
     },
     "h264-mkv.mkv": {
      "rival": 1.43,
      "by": "mpv-lowlat-file",
      "app-file": 0.95,
      "app": 0.77,
      "app-pre": 0.06,
      "app-tun": 0.61,
      "app-pre-tun": 0.05
     },
     "hevc.mkv": {
      "rival": 0.85,
      "by": "mpv-lowlat-file",
      "app-file": 0.49,
      "app": 0.28,
      "app-pre": 0.03,
      "app-tun": 0.28,
      "app-pre-tun": 0.03
     },
     "av1.mp4": {
      "rival": 2.22,
      "by": "hazel-file",
      "app-file": 1.74,
      "app": 0.78,
      "app-pre": 0.05,
      "app-tun": 0.64,
      "app-pre-tun": 0.05
     },
     "vp9.webm": {
      "rival": 1.48,
      "by": "hazel-file",
      "app-file": 0.99,
      "app": 0.8,
      "app-pre": 0.06,
      "app-tun": 0.65,
      "app-pre-tun": 0.06
     },
     "h264-ts.ts": {
      "rival": 1.51,
      "by": "mpv-lowlat-file",
      "app-file": 1.05,
      "app": 0.75,
      "app-pre": 0.06,
      "app-tun": 0.61,
      "app-pre-tun": 0.06
     },
     "mpeg4.avi": {
      "rival": 3.57,
      "by": "vlc-c100-file",
      "app-file": 2.14,
      "app": 0.88,
      "app-pre": 0.06,
      "app-tun": 0.74,
      "app-pre-tun": 0.06
     },
     "mpeg2.mpg": {
      "rival": 3.25,
      "by": "vlc-c300-file",
      "app-file": 1.35,
      "app": 0.82,
      "app-pre": 0.05,
      "app-tun": 0.68,
      "app-pre-tun": 0.05
     },
     "wmv2.wmv": {
      "rival": 1.99,
      "by": "hazel-file",
      "app-file": 1.5,
      "app": 0.85,
      "app-pre": 0.06,
      "app-tun": 0.71,
      "app-pre-tun": 0.05
     }
    },
    "mid": {
     "rival": 2.01,
     "app-file": 1.43,
     "app": 0.77,
     "app-pre": 0.06,
     "app-tun": 0.63,
     "app-pre-tun": 0.05
    },
    "gain": {
     "app-file": {
      "min": 1.3,
      "mid": 1.5
     },
     "app": {
      "min": 1.9,
      "mid": 2.8
     },
     "app-pre": {
      "min": 24.9,
      "mid": 35.3
     },
     "app-tun": {
      "min": 2.3,
      "mid": 3.2
     },
     "app-pre-tun": {
      "min": 25.6,
      "mid": 36.6
     }
    }
   },
   "seek": {
    "rows": {
     "h264-faststart.mp4": {
      "rival": 2.2,
      "by": "hazel-file",
      "app-file": 0.53,
      "app": 0.53,
      "app-pre": 0.52,
      "app-tun": 0.54,
      "app-pre-tun": 0.58
     },
     "h264-moov-end.mp4": {
      "rival": 2.5,
      "by": "hazel-file",
      "app-file": 0.53,
      "app": 0.53,
      "app-pre": 0.57,
      "app-tun": 0.55,
      "app-pre-tun": 0.56
     },
     "h264-mkv.mkv": {
      "rival": 2.46,
      "by": "hazel-file",
      "app-file": 0.56,
      "app": 0.52,
      "app-pre": 0.52,
      "app-tun": 0.55,
      "app-pre-tun": 0.55
     },
     "hevc.mkv": {
      "rival": 2.47,
      "by": "mpv-lowlat-file",
      "app-file": 0.46,
      "app": 0.46,
      "app-pre": 0.41,
      "app-tun": 0.47,
      "app-pre-tun": 0.47
     },
     "av1.mp4": {
      "rival": 2.24,
      "by": "hazel-file",
      "app-file": 0.6,
      "app": 0.48,
      "app-pre": 0.48,
      "app-tun": 0.5,
      "app-pre-tun": 0.54
     },
     "vp9.webm": {
      "rival": 2.26,
      "by": "vlc-c300-file",
      "app-file": 0.56,
      "app": 0.69,
      "app-pre": 0.65,
      "app-tun": 0.69,
      "app-pre-tun": 0.79
     },
     "h264-ts.ts": {
      "rival": 7.33,
      "by": "hazel-file",
      "app-file": 2.85,
      "app": 0.53,
      "app-pre": 0.52,
      "app-tun": 0.54,
      "app-pre-tun": 0.57
     },
     "mpeg4.avi": {
      "rival": 1.87,
      "by": "mpv-lowlat-file",
      "app-file": 0.4,
      "app": 0.49,
      "app-pre": 0.49,
      "app-tun": 0.53,
      "app-pre-tun": 0.56
     },
     "mpeg2.mpg": {
      "rival": 3.79,
      "by": "vlc-fast-file",
      "app-file": 1.13,
      "app": 0.55,
      "app-pre": 0.54,
      "app-tun": 0.57,
      "app-pre-tun": 0.59
     },
     "wmv2.wmv": {
      "rival": 2.25,
      "by": "mpv-fast-file",
      "app-file": 0.58,
      "app": 0.47,
      "app-pre": 0.47,
      "app-tun": 0.52,
      "app-pre-tun": 0.53
     }
    },
    "mid": {
     "rival": 2.36,
     "app-file": 0.56,
     "app": 0.53,
     "app-pre": 0.52,
     "app-tun": 0.54,
     "app-pre-tun": 0.56
    },
    "gain": {
     "app-file": {
      "min": 2.6,
      "mid": 4.1
     },
     "app": {
      "min": 3.3,
      "mid": 4.7
     },
     "app-pre": {
      "min": 3.5,
      "mid": 4.7
     },
     "app-tun": {
      "min": 3.3,
      "mid": 4.5
     },
     "app-pre-tun": {
      "min": 2.9,
      "mid": 4.3
     }
    }
   },
   "resume": {
    "rows": {
     "h264-faststart.mp4": {
      "rival": 3.71,
      "by": "mpv-lowlat-file",
      "app-file": 1.8,
      "app": 1.07,
      "app-pre": 0.06,
      "app-tun": 0.95,
      "app-pre-tun": 0.06
     },
     "h264-moov-end.mp4": {
      "rival": 3.41,
      "by": "mpv-lowlat-file",
      "app-file": 1.94,
      "app": 1.06,
      "app-pre": 0.06,
      "app-tun": 0.95,
      "app-pre-tun": 0.06
     },
     "h264-mkv.mkv": {
      "rival": 3.15,
      "by": "mpv-lowlat-file",
      "app-file": 1.26,
      "app": 1.07,
      "app-pre": 0.06,
      "app-tun": 1.38,
      "app-pre-tun": 0.06
     },
     "hevc.mkv": {
      "rival": 2.33,
      "by": "mpv-lowlat-file",
      "app-file": 1.06,
      "app": 0.83,
      "app-pre": 0.04,
      "app-tun": 0.94,
      "app-pre-tun": 0.04
     },
     "av1.mp4": {
      "rival": 3.59,
      "by": "hazel-file",
      "app-file": 1.82,
      "app": 0.96,
      "app-pre": 0.05,
      "app-tun": 1.07,
      "app-pre-tun": 0.05
     },
     "vp9.webm": {
      "rival": 3.9,
      "by": "mpv-lowlat-file",
      "app-file": 1.38,
      "app": 1.24,
      "app-pre": 0.06,
      "app-tun": 1.07,
      "app-pre-tun": 0.06
     },
     "h264-ts.ts": {
      "rival": 14.25,
      "by": "hazel-file",
      "app-file": 4.9,
      "app": 1.08,
      "app-pre": 0.06,
      "app-tun": 0.95,
      "app-pre-tun": 0.06
     },
     "mpeg4.avi": {
      "rival": 4.42,
      "by": "mpv-lowlat-file",
      "app-file": 1.76,
      "app": 1.03,
      "app-pre": 0.05,
      "app-tun": 1.2,
      "app-pre-tun": 0.05
     },
     "mpeg2.mpg": {
      "rival": 3.94,
      "by": "vlc-c100-file",
      "app-file": 2.02,
      "app": 1.11,
      "app-pre": 0.05,
      "app-tun": 1.22,
      "app-pre-tun": 0.05
     },
     "wmv2.wmv": {
      "rival": 2.49,
      "by": "mpv-lowlat-file",
      "app-file": 1.59,
      "app": 0.97,
      "app-pre": 0.05,
      "app-tun": 0.97,
      "app-pre-tun": 0.05
     }
    },
    "mid": {
     "rival": 3.65,
     "app-file": 1.78,
     "app": 1.06,
     "app-pre": 0.06,
     "app-tun": 1.02,
     "app-pre-tun": 0.05
    },
    "gain": {
     "app-file": {
      "min": 1.6,
      "mid": 2.1
     },
     "app": {
      "min": 2.6,
      "mid": 3.3
     },
     "app-pre": {
      "min": 46.0,
      "mid": 62.9
     },
     "app-tun": {
      "min": 2.3,
      "mid": 3.5
     },
     "app-pre-tun": {
      "min": 48.7,
      "mid": 64.5
     }
    }
   }
  }
 },
 "score": {
  "cells": 300,
  "behind": 0
 },
 "lan": {
  "cells": 100,
  "behind": 91,
  "worstMs": 39
 },
 "say": {
  "date": "2026-12-20",
  "cells": "300",
  "behind": "0",
  "lan.cells": "100",
  "lan.behind": "91",
  "lan.worst": "39",
  "v.vlc": "3.0.24",
  "v.mpv": "0.40.0",
  "v.ffmpeg": "7.1",
  "v.jellyfin": "12.4.0",
  "wan.first.rival": "0.76",
  "wan.first.app-file": "0.61",
  "wan.first.app": "0.30",
  "wan.first.app-pre": "0.06",
  "wan.first.app-tun": "0.28",
  "wan.first.app-pre-tun": "0.06",
  "wan.seek.rival": "0.65",
  "wan.seek.app-file": "0.23",
  "wan.seek.app": "0.24",
  "wan.seek.app-pre": "0.24",
  "wan.seek.app-tun": "0.23",
  "wan.seek.app-pre-tun": "0.23",
  "wan.resume.rival": "1.04",
  "wan.resume.app-file": "0.69",
  "wan.resume.app": "0.42",
  "wan.resume.app-pre": "0.06",
  "wan.resume.app-tun": "0.44",
  "wan.resume.app-pre-tun": "0.05",
  "far.first.rival": "2.01",
  "far.first.app-file": "1.43",
  "far.first.app": "0.77",
  "far.first.app-pre": "0.06",
  "far.first.app-tun": "0.63",
  "far.first.app-pre-tun": "0.05",
  "far.seek.rival": "2.36",
  "far.seek.app-file": "0.56",
  "far.seek.app": "0.53",
  "far.seek.app-pre": "0.52",
  "far.seek.app-tun": "0.54",
  "far.seek.app-pre-tun": "0.56",
  "far.resume.rival": "3.65",
  "far.resume.app-file": "1.78",
  "far.resume.app": "1.06",
  "far.resume.app-pre": "0.06",
  "far.resume.app-tun": "1.02",
  "far.resume.app-pre-tun": "0.05",
  "least.app-file": "1.1",
  "least.app": "1.4",
  "least.app-pre": "2.2",
  "least.app-tun": "1.7",
  "least.app-pre-tun": "2.3",
  "server.cells": "240",
  "least.server": "1.4"
 }
};
