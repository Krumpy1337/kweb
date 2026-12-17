static u8 tcp_dst_ip[4];
static u8 tcp_dst_mac[6];
static int tcp_sport;
static int tcp_next_port;
static int tcp_dport;
static int tcp_seq;
static int tcp_ack;
static u8 http_buf[131072];
static u8* http_dst;
static int http_cap;
static int http_len;

int net_get_be32(u8* b, int off) {
    let hi = net_get_be16(b, off);
    let lo = net_get_be16(b, off + 2);
    return (hi << 16) | lo;
}

int tcp_checksum(int tcp_len) {
    let sum = 0;
    sum = sum + net_get_be16(net_ip, 0) + net_get_be16(net_ip, 2);
    sum = sum + net_get_be16(tcp_dst_ip, 0) + net_get_be16(tcp_dst_ip, 2);
    sum = sum + 6 + tcp_len;
    let i = 0;
    let steps = 0;
    while (steps < limit_net_bytes()) {
        steps = steps + 1;
        if (i + 1 >= tcp_len) {
            if (i < tcp_len) { sum = sum + ((int)net_tx[34 + i] << 8); }
            sum = (sum & 0xFFFF) + (sum >> 16);
            sum = (sum & 0xFFFF) + (sum >> 16);
            return (~sum) & 0xFFFF;
        }
        sum = sum + net_get_be16(net_tx, 34 + i);
        i = i + 2;
    }
    k_warn_limit("tcp_csum");
    return 0;
}

bool tcp_send_seg(int flags, u8* payload, int plen) {
    let tcp_len = 20 + plen;
    let ip_len = 20 + tcp_len;
    buf_copy(net_tx, tcp_dst_mac, 6);
    buf_copy((u8*)((int)net_tx + 6), vnet_mac, 6);
    net_put_be16(net_tx, 12, 0x0800);
    net_tx[14] = (u8)0x45; net_tx[15] = (u8)0;
    net_put_be16(net_tx, 16, ip_len);
    net_put_be16(net_tx, 18, 0x4B54);
    net_put_be16(net_tx, 20, 0x4000);
    net_tx[22] = (u8)64; net_tx[23] = (u8)6;
    net_put_be16(net_tx, 24, 0);
    buf_copy((u8*)((int)net_tx + 26), net_ip, 4);
    buf_copy((u8*)((int)net_tx + 30), tcp_dst_ip, 4);
    net_put_be16(net_tx, 24, net_checksum(net_tx, 14, 20));
    net_put_be16(net_tx, 34, tcp_sport);
    net_put_be16(net_tx, 36, tcp_dport);
    net_put_be32(net_tx, 38, tcp_seq);
    net_put_be32(net_tx, 42, tcp_ack);
    net_tx[46] = (u8)0x50;
    net_tx[47] = (u8)flags;
    net_put_be16(net_tx, 48, 1460);
    net_put_be16(net_tx, 50, 0);
    net_put_be16(net_tx, 52, 0);
    if (plen > 0) { buf_copy((u8*)((int)net_tx + 54), payload, plen); }
    net_put_be16(net_tx, 50, tcp_checksum(tcp_len));
    return vnet_send(net_tx, 14 + ip_len);
}

bool tcp_connect(u8* ip, int port) {
    buf_copy(tcp_dst_ip, ip, 4);
    if (!net_route_mac(tcp_dst_ip, tcp_dst_mac)) {
        con_puts("http: ARP resolve failed\n");
        return false;
    }
    net_drain_rx();
    tcp_next_port = tcp_next_port + 1;
    tcp_sport = 49152 + ((tcp_next_port * 13 + (int)pit_ticks) & 0x3FFF);
    tcp_dport = port;
    tcp_seq = 0x100000;
    tcp_ack = 0;
    if (!tcp_send_seg(0x02, net_tx, 0)) {
        con_puts("http: SYN tx failed\n");
        return false;
    }
    let t0 = pit_ticks;
    let retried = 0;
    let steps = 0;
    while (steps < limit_poll_spins()) {
        steps = steps + 1;
        if (pit_ticks - t0 > (u64)250) {
            con_puts("http: SYN-ACK timeout\n");
            return false;
        }
        if (pit_ticks - t0 > (u64)100 && retried == 0) {
            retried = 1;
            let _r = tcp_send_seg(0x02, net_tx, 0);
        }
        let n = vnet_recv(net_rx);
        if (n >= 54 && net_get_be16(net_rx, 12) == 0x0800 && net_rx[23] == (u8)6 && net_get_be16(net_rx, 36) == tcp_sport && ((int)net_rx[47] & 0x12) == 0x12) {
            tcp_seq = tcp_seq + 1;
            tcp_ack = net_get_be32(net_rx, 38) + 1;
            return tcp_send_seg(0x10, net_tx, 0);
        }
        if (n >= 42) { net_reply_arp_if_req(n); }
        hlt();
    }
    k_warn_limit("tcp_connect");
    return false;
}

static u8 http_req[512];

int http_append(int pos, u8* s, int len) {
    buf_copy((u8*)((int)http_req + pos), s, len);
    return pos + len;
}

bool http_handle_pkt() {
    let n = vnet_recv(net_rx);
    if (n < 42) { return false; }
    if (n < 54 || net_get_be16(net_rx, 12) != 0x0800 || net_rx[23] != (u8)6 || net_get_be16(net_rx, 36) != tcp_sport) {
        net_reply_arp_if_req(n);
        return false;
    }
    let ip_tot = net_get_be16(net_rx, 16);
    let doff = (((int)net_rx[46] >> 4) & 15) * 4;
    let dlen = ip_tot - 20 - doff;
    let seq = net_get_be32(net_rx, 38);
    if (dlen > 0) {
        if (seq == tcp_ack && http_len + dlen < http_cap) {
            buf_copy((u8*)((int)http_dst + http_len), (u8*)((int)net_rx + 34 + doff), dlen);
            http_len = http_len + dlen;
            tcp_ack = tcp_ack + dlen;
        }
        let ok = tcp_send_seg(0x10, net_tx, 0);
    }
    if (((int)net_rx[47] & 0x01) != 0 && seq + dlen == tcp_ack) {
        tcp_ack = tcp_ack + 1;
        let ok = tcp_send_seg(0x11, net_tx, 0);
        return true;
    }
    return false;
}

int http_body_offset(u8* buf, int len) {
    let i = 0;
    let steps = 0;
    while (steps < limit_ramfs_bytes()) {
        steps = steps + 1;
        if (i + 3 >= len) { return -1; }
        if (buf[i] == (u8)13 && buf[i + 1] == (u8)10 && buf[i + 2] == (u8)13 && buf[i + 3] == (u8)10) {
            return i + 4;
        }
        i = i + 1;
    }
    k_warn_limit("http_body_off");
    return -1;
}

bool http_status_ok(u8* buf, int len) {
    if (len < 12) { return false; }
    return buf[9] == (u8)50 && buf[10] == (u8)48 && buf[11] == (u8)48;
}

int http_get_into(u8* host, int hlen, int port, u8* path, int plen, u8* dst, int cap) {
    http_dst = dst;
    http_cap = cap;
    http_len = 0;
    if (!net_parse_ip(host, hlen, tcp_dst_ip)) {
        if (!net_dns_resolve(host, hlen, tcp_dst_ip)) {
            con_puts("http: DNS failed\n");
            return -1;
        }
    }
    if (!tcp_connect(tcp_dst_ip, port)) {
        con_puts("http: TCP connect failed\n");
        return -1;
    }
    let r = 0;
    r = http_append(r, (u8*)"GET ", 4);
    r = http_append(r, path, plen);
    r = http_append(r, (u8*)" HTTP/1.0\r\nHost: ", 17);
    r = http_append(r, host, hlen);
    r = http_append(r, (u8*)"\r\nConnection: close\r\n\r\n", 23);
    if (!tcp_send_seg(0x18, http_req, r)) { return -1; }
    tcp_seq = tcp_seq + r;

    let done = false;
    let t0 = pit_ticks;
    let last_rx = pit_ticks;
    let prev_len = 0;
    let steps = 0;
    while (steps < limit_poll_spins()) {
        steps = steps + 1;
        if (done || pit_ticks - t0 > (u64)600) { return http_len; }
        if (http_len > 0 && pit_ticks - last_rx > (u64)70) { return http_len; }
        done = http_handle_pkt();
        if (http_len != prev_len) {
            prev_len = http_len;
            last_rx = pit_ticks;
        }
        hlt();
    }
    k_warn_limit("http_get");
    return http_len;
}

int http_copy_hdr_val(u8* buf, int len, int p, u8* out, int cap) {
    if (p < len && buf[p] == (u8)32) { p = p + 1; }
    let n = 0;
    let s2 = 0;
    while (s2 < limit_ramfs_scan()) {
        s2 = s2 + 1;
        if (p >= len || n >= cap - 1 || buf[p] == (u8)13 || buf[p] == (u8)10) { return n; }
        out[n] = buf[p]; n = n + 1; p = p + 1;
    }
    k_warn_limit("http_loc2");
    return n;
}

int http_find_location(u8* buf, int len, u8* out, int cap) {
    let i = 0;
    let steps = 0;
    while (steps < limit_str_len()) {
        steps = steps + 1;
        if (i + 10 >= len) { return 0; }
        if (buf[i] == (u8)13 && buf[i + 1] == (u8)10 && buf[i + 2] == (u8)13 && buf[i + 3] == (u8)10) { return 0; }
        let c0 = (int)buf[i];
        let c1 = (int)buf[i + 1];
        let c2 = (int)buf[i + 2];
        let c3 = (int)buf[i + 3];
        if ((c0 == 76 || c0 == 108) && (c1 == 79 || c1 == 111) && (c2 == 67 || c2 == 99) && (c3 == 65 || c3 == 97) && buf[i + 8] == (u8)58) {
            return http_copy_hdr_val(buf, len, i + 9, out, cap);
        }
        i = i + 1;
    }
    k_warn_limit("http_loc");
    return 0;
}

int http_get_port(u8* host, int hlen, int port, u8* path, int plen) {
    return http_get_into(host, hlen, port, path, plen, http_buf, 131068);
}

int http_get(u8* host, int hlen, u8* path, int plen) {
    return http_get_port(host, hlen, 80, path, plen);
}

void cmd_curl(u8* host, int hlen) {
    let n = http_get(host, hlen, (u8*)"/", 1);
    if (n <= 0) { return; }
    let show = n;
    if (show > 512) { show = 512; }
    con_put_buf_long(http_buf, show);
    con_putc((u8)10);
}
