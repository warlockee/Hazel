// 牵线服务（只交换连接信息，视频不经过它）和探测外网地址用的公共服务
// 先走本站自己的地址：打开网页的那条连接现成的，不用再查域名、再握手（国内实测省半秒多）；没回音再走单独的那个
export const SIGNAL = ["/signal", "https://signal.hazel.direct/web"];
export const STUN = ["stun.cloudflare.com:3478", "stun.l.google.com:19302"];
