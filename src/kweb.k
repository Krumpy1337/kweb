const KWEB_ROWS = 256;
const KWEB_COLS = 104;
const KWEB_MAX_LINKS = 64;

static u8 kw_url[256];
static int kw_url_len;
static u8 kw_hist[2048];
static int kw_hist_len[8];
static int kw_hist_cnt;
static int kw_hist_pos;
static u8 kw_loc_buf[256];
static u8 kw_status[64];
static int kw_status_len;
static u8 kw_lines[26624];
static u8 kw_ccol[26624];
static u8 kw_lcol[256];
static u8 kw_lkind[256];
static int kw_row;
static int kw_col;
static int kw_scroll;
static int kw_wrap_cols;
static u8 kw_host[64];
static int kw_host_len;
static u8 kw_path[256];

static u8 kw_form_act[64];
static int kw_form_alen;
static u8 kw_inp_name[32];
static int kw_inp_nlen;
static u8 kw_inp_val[64];
static int kw_inp_vlen;
static int kw_inp_row;
static int kw_sub_row;
static int kw_focus_inp;

static int kw_link_row[64];
static int kw_link_c0[64];
static int kw_link_c1[64];
static u8 kw_link_href[10240];
static int kw_link_hlen[64];
static int kw_link_cnt;
static int kw_cur_link;

void kweb_set_status(char* s) {
    let l = cstr_len(s);
    if (l > 63) { l = 63; }
    buf_copy(kw_status, (u8*)s, l);
    kw_status_len = l;
}

void kweb_clear_row(int r) {
    let base = r * KWEB_COLS;
    let c = 0;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if (c >= KWEB_COLS) { kw_lcol[r] = (u8)15; kw_lkind[r] = (u8)0; return; }
        kw_lines[base + c] = (u8)32;
        kw_ccol[base + c] = (u8)15;
        c = c + 1;
    }
    k_warn_limit("kweb_clr_row");
}

void kweb_clear_page() {
    kw_link_cnt = 0;
    kw_cur_link = -1;
    kw_inp_row = -1;
    kw_sub_row = -1;
    kw_inp_vlen = 0;
    kw_focus_inp = 0;
    kw_form_act[0] = (u8)47;
    kw_form_alen = 1;
    kw_inp_name[0] = (u8)113;
    kw_inp_nlen = 1;
    let r = 0;
    let steps = 0;
    while (steps < limit_kweb_rows()) {
        steps = steps + 1;
        if (r >= KWEB_ROWS) { kw_row = 0; kw_col = 0; kw_scroll = 0; return; }
        kweb_clear_row(r);
        r = r + 1;
    }
    k_warn_limit("kweb_clr_pg");
}

void kweb_newline() {
    if (kw_row + 1 >= KWEB_ROWS) { return; }
    kw_row = kw_row + 1;
    kw_col = 0;
}

void kweb_ensure_nl() {
    if (kw_col > 0) { kweb_newline(); }
}

void kweb_move_tail(int base, int nbase, int sp) {
    let k = 0;
    let j = sp + 1;
    let s2 = 0;
    while (s2 < limit_line_bytes()) {
        s2 = s2 + 1;
        if (j >= kw_col) { kw_row = kw_row + 1; kw_col = k; return; }
        kw_lines[nbase + k] = kw_lines[base + j];
        kw_ccol[nbase + k] = kw_ccol[base + j];
        kw_lines[base + j] = (u8)32;
        kw_ccol[base + j] = (u8)15;
        k = k + 1;
        j = j + 1;
    }
    k_warn_limit("kweb_mtail");
}

void kweb_wrap_word(int col_idx, int kind) {
    let base = kw_row * KWEB_COLS;
    let sp = kw_col - 1;
    let s1 = 0;
    while (s1 < limit_line_bytes()) {
        s1 = s1 + 1;
        if (sp <= 0 || kw_lines[base + sp] == (u8)32) {
            if (sp <= 10 || kw_row + 1 >= KWEB_ROWS) { kweb_newline(); return; }
            let nbase = (kw_row + 1) * KWEB_COLS;
            kw_lcol[kw_row + 1] = (u8)col_idx;
            kw_lkind[kw_row + 1] = (u8)kind;
            kweb_move_tail(base, nbase, sp);
            return;
        }
        sp = sp - 1;
    }
    k_warn_limit("kweb_wrap");
}

void kweb_putc(u8 ch, int col_idx, int kind) {
    if (kw_row >= KWEB_ROWS) { return; }
    if (ch == (u8)10) { kweb_newline(); return; }
    if (ch < (u8)32 || ch > (u8)126) { return; }
    if (kw_col == 0) { kw_lcol[kw_row] = (u8)col_idx; kw_lkind[kw_row] = (u8)kind; }
    let idx = kw_row * KWEB_COLS + kw_col;
    kw_lines[idx] = ch;
    kw_ccol[idx] = (u8)col_idx;
    kw_col = kw_col + 1;
    let wrap = kw_wrap_cols;
    if (wrap < 40) { wrap = 74; }
    if (kind == 1 && wrap > 36) { wrap = 36; }
    if (kw_col >= wrap) {
        if (ch == (u8)32) { kweb_newline(); }
        else { kweb_wrap_word(col_idx, kind); }
    }
}

void kweb_puts(char* s, int col_idx, int kind) {
    let i = 0;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if ((u8)s[i] == (u8)0) { return; }
        kweb_putc((u8)s[i], col_idx, kind);
        i = i + 1;
    }
    k_warn_limit("kweb_puts");
}

void kweb_init() {
    let def_url = "http://frogfind.com/";
    kw_url_len = cstr_len(def_url);
    buf_copy(kw_url, (u8*)def_url, kw_url_len);
    kw_hist_cnt = 0;
    kw_hist_pos = -1;
    kw_host_len = 0;
    kw_wrap_cols = 74;
    kweb_set_status("Ready - press Enter for FrogFind, or type a search query");
    kweb_clear_page();
    kweb_puts("kweb 0.2.0 - FrogFind Web Browser", 11, 1);
    kweb_newline();
    kweb_puts("Type a URL OR any search term in the bar above and press Enter!", 15, 0);
    kweb_newline();
    kweb_puts("Click [FrogFind], [nextstep], or [pkg.krumpy] to browse.", 15, 0);
    kweb_newline();
    kweb_newline();
    kweb_puts("* Working HTML <input> search boxes & clickable <a> links", 10, 0);
    kweb_newline();
    kweb_puts("* Direct HTTP/1.0 + HTTPS gateway via 10.0.0.73", 13, 0);
    kweb_newline();
}

int kweb_find_char(u8* u, int len, u8 target) {
    let i = 0;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if (i >= len) { return -1; }
        if (u[i] == target) { return i; }
        i = i + 1;
    }
    k_warn_limit("kweb_fch");
    return -1;
}

bool kweb_tag_is(u8* body, int pos, int blen, char* tag) {
    let tlen = cstr_len(tag);
    if (pos + tlen > blen) { return false; }
    let i = 0;
    let steps = 0;
    while (steps < limit_swatch()) {
        steps = steps + 1;
        if (i >= tlen) { return true; }
        let a = (int)body[pos + i];
        let b = (int)(u8)tag[i];
        if (a >= 65 && a <= 90) { a = a + 32; }
        if (a != b) { return false; }
        i = i + 1;
    }
    k_warn_limit("kweb_tag_is");
    return false;
}

int kweb_copy_attr_val(u8* body, int start, int blen, u8* out, int cap) {
    let q = body[start];
    let p = start;
    if (q == (u8)34 || q == (u8)39) { p = p + 1; } else { q = (u8)32; }
    let n = 0;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if (p >= blen || n >= cap - 1) { return n; }
        let c = body[p];
        if (c == q || c == (u8)62 || (q == (u8)32 && c == (u8)32)) { return n; }
        if (c == (u8)38 && p + 4 < blen && body[p + 1] == (u8)97 && body[p + 2] == (u8)109 && body[p + 3] == (u8)112 && body[p + 4] == (u8)59) {
            out[n] = (u8)38; n = n + 1; p = p + 5;
        } else {
            out[n] = c; n = n + 1; p = p + 1;
        }
    }
    k_warn_limit("kweb_aval");
    return n;
}

int kweb_extract_attr(u8* body, int p, int blen, char* attr, u8* out, int cap) {
    let alen = cstr_len(attr);
    let i = p;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if (i >= blen || body[i] == (u8)62) { return 0; }
        if (kweb_tag_is(body, i, blen, attr) && i + alen < blen && body[i + alen] == (u8)61) {
            return kweb_copy_attr_val(body, i + alen + 1, blen, out, cap);
        }
        i = i + 1;
    }
    k_warn_limit("kweb_eattr");
    return 0;
}

static u8 kw_tmp_attr[160];

void kweb_put_slice(u8* src, int len, int col_idx, int kind) {
    let j = 0;
    let s2 = 0;
    while (s2 < limit_ramfs_name()) {
        s2 = s2 + 1;
        if (j >= len) { return; }
        kweb_putc(src[j], col_idx, kind);
        j = j + 1;
    }
    k_warn_limit("kweb_psl");
}

void kweb_handle_input_tag(u8* body, int p, int blen, int* last_sp) {
    let tlen = kweb_extract_attr(body, p, blen, "type", kw_tmp_attr, 32);
    if (tlen > 0 && buf_eq(kw_tmp_attr, tlen, "hidden")) { return; }
    if (tlen > 0 && buf_eq(kw_tmp_attr, tlen, "submit")) {
        kweb_ensure_nl();
        kw_sub_row = kw_row;
        let vlen = kweb_extract_attr(body, p, blen, "value", kw_tmp_attr, 32);
        if (vlen > 0) { kweb_put_slice(kw_tmp_attr, vlen, 15, 2); }
        else { kweb_puts("Search", 15, 2); }
        kweb_newline();
        *last_sp = 1;
        return;
    }
    kweb_ensure_nl();
    if (kw_inp_row < 0) {
        kw_inp_row = kw_row;
        let nlen = kweb_extract_attr(body, p, blen, "name", kw_inp_name, 30);
        if (nlen > 0) { kw_inp_nlen = nlen; }
    }
    kweb_puts(" ", 7, 3);
    kweb_newline();
    *last_sp = 1;
}

void kweb_handle_link_tag(u8* body, int p, int blen, int* cur_col) {
    *cur_col = 13;
    if (kw_link_cnt >= KWEB_MAX_LINKS) { return; }
    let hlen = kweb_extract_attr(body, p, blen, "href", kw_tmp_attr, 158);
    if (hlen <= 0) { return; }
    kw_cur_link = kw_link_cnt;
    kw_link_row[kw_link_cnt] = kw_row;
    kw_link_c0[kw_link_cnt] = kw_col;
    kw_link_c1[kw_link_cnt] = kw_col + 12;
    buf_copy((u8*)((int)kw_link_href + kw_link_cnt * 160), kw_tmp_attr, hlen);
    kw_link_hlen[kw_link_cnt] = hlen;
    kw_link_cnt = kw_link_cnt + 1;
}

void kweb_handle_block_tag(u8* body, int p, int blen, int* cur_col, int* cur_kind, int* last_sp) {
    if (kweb_tag_is(body, p, blen, "h1")) { kweb_ensure_nl(); *cur_col = 11; *cur_kind = 1; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "h2") || kweb_tag_is(body, p, blen, "h3")) { kweb_ensure_nl(); *cur_col = 11; *cur_kind = 4; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "/h1") || kweb_tag_is(body, p, blen, "/h2") || kweb_tag_is(body, p, blen, "/h3")) {
        kweb_ensure_nl(); kweb_newline(); *cur_col = 15; *cur_kind = 0; *last_sp = 1; return;
    }
    if (kweb_tag_is(body, p, blen, "pre") || kweb_tag_is(body, p, blen, "code")) { kweb_ensure_nl(); *cur_col = 10; *cur_kind = 5; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "/pre") || kweb_tag_is(body, p, blen, "/code")) { kweb_ensure_nl(); *cur_col = 15; *cur_kind = 0; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "blockquote")) { kweb_ensure_nl(); *cur_col = 15; *cur_kind = 7; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "/blockquote")) { kweb_ensure_nl(); *cur_col = 15; *cur_kind = 0; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "hr")) { kweb_ensure_nl(); kw_lkind[kw_row] = (u8)6; kweb_newline(); *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "b>") || kweb_tag_is(body, p, blen, "strong")) { *cur_col = 14; return; }
    if (kweb_tag_is(body, p, blen, "/b") || kweb_tag_is(body, p, blen, "/strong")) { *cur_col = 15; return; }
    if (kweb_tag_is(body, p, blen, "/th")) { kweb_puts(": ", 14, *cur_kind); *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "/td")) { kweb_puts("  ", 15, *cur_kind); *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "li")) { kweb_ensure_nl(); kweb_puts("* ", 10, 0); *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "/p")) { kweb_ensure_nl(); kweb_newline(); *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "br") || kweb_tag_is(body, p, blen, "p>") || kweb_tag_is(body, p, blen, "/div") || kweb_tag_is(body, p, blen, "/label") || kweb_tag_is(body, p, blen, "/tr")) {
        kweb_ensure_nl(); *last_sp = 1;
    }
}

void kweb_handle_tag(u8* body, int p, int blen, int* skip_blk, int* cur_col, int* cur_kind, int* last_sp) {
    if (kweb_tag_is(body, p, blen, "head") || kweb_tag_is(body, p, blen, "script") || kweb_tag_is(body, p, blen, "style")) { *skip_blk = 1; return; }
    if (kweb_tag_is(body, p, blen, "/head") || kweb_tag_is(body, p, blen, "/script") || kweb_tag_is(body, p, blen, "/style")) { *skip_blk = 0; return; }
    if (*skip_blk != 0) { return; }
    if (kweb_tag_is(body, p, blen, "form")) {
        let al = kweb_extract_attr(body, p, blen, "action", kw_form_act, 62);
        if (al > 0) { kw_form_alen = al; }
        return;
    }
    if (kweb_tag_is(body, p, blen, "input")) { kweb_handle_input_tag(body, p, blen, last_sp); return; }
    if (kweb_tag_is(body, p, blen, "button")) { kweb_ensure_nl(); kw_sub_row = kw_row; *cur_col = 15; *cur_kind = 2; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "/button")) { kweb_ensure_nl(); *cur_col = 15; *cur_kind = 0; *last_sp = 1; return; }
    if (kweb_tag_is(body, p, blen, "a ")) { kweb_handle_link_tag(body, p, blen, cur_col); return; }
    if (kweb_tag_is(body, p, blen, "/a")) {
        *cur_col = 15;
        if (kw_cur_link >= 0 && kw_link_row[kw_cur_link] == kw_row) { kw_link_c1[kw_cur_link] = kw_col; }
        kw_cur_link = -1;
        return;
    }
    kweb_handle_block_tag(body, p, blen, cur_col, cur_kind, last_sp);
}

int kweb_decode_entity(u8* body, int i, int blen, u8* out_ch) {
    if (i + 5 < blen && body[i + 1] == (u8)110 && body[i + 2] == (u8)98 && body[i + 3] == (u8)115 && body[i + 4] == (u8)112 && body[i + 5] == (u8)59) {
        *out_ch = (u8)32; return 6;
    }
    if (i + 4 < blen && body[i + 1] == (u8)97 && body[i + 2] == (u8)109 && body[i + 3] == (u8)112 && body[i + 4] == (u8)59) {
        *out_ch = (u8)38; return 5;
    }
    if (i + 5 < blen && body[i + 1] == (u8)113 && body[i + 2] == (u8)117 && body[i + 3] == (u8)111 && body[i + 4] == (u8)116 && body[i + 5] == (u8)59) {
        *out_ch = (u8)34; return 6;
    }
    if (i + 3 < blen && body[i + 1] == (u8)108 && body[i + 2] == (u8)116 && body[i + 3] == (u8)59) {
        *out_ch = (u8)60; return 4;
    }
    if (i + 3 < blen && body[i + 1] == (u8)103 && body[i + 2] == (u8)116 && body[i + 3] == (u8)59) {
        *out_ch = (u8)62; return 4;
    }
    *out_ch = (u8)38;
    return 1;
}

void kweb_parse_html(u8* body, int blen) {
    kweb_clear_page();
    let in_tag = 0;
    let skip_blk = 0;
    let cur_col = 15;
    let cur_kind = 0;
    let last_sp = 1;
    let i = 0;
    let steps = 0;
    while (steps < limit_http_bytes()) {
        steps = steps + 1;
        if (i >= blen || kw_row >= KWEB_ROWS - 1) { return; }
        let ch = body[i];
        if (ch == (u8)60) {
            in_tag = 1;
            kweb_handle_tag(body, i + 1, blen, &skip_blk, &cur_col, &cur_kind, &last_sp);
        } else if (ch == (u8)62) {
            in_tag = 0;
        }
        if (ch != (u8)60 && ch != (u8)62 && in_tag == 0 && skip_blk == 0) {
            let adv = 1;
            if (ch == (u8)38) { adv = kweb_decode_entity(body, i, blen, &ch); }
            let is_ws = (ch == (u8)10 || ch == (u8)13 || ch == (u8)9 || ch == (u8)32);
            if (is_ws && last_sp == 0) { kweb_putc((u8)32, cur_col, cur_kind); last_sp = 1; }
            if (!is_ws) { kweb_putc(ch, cur_col, cur_kind); last_sp = 0; }
            i = i + adv;
        } else {
            i = i + 1;
        }
    }
    k_warn_limit("kweb_html");
}

void kweb_build_query_url(u8* host, int hlen, u8* act, int alen, u8* name, int nlen, u8* val, int vlen) {
    let p = 0;
    buf_copy(kw_url, (u8*)"http://", 7); p = 7;
    buf_copy((u8*)((int)kw_url + p), host, hlen); p = p + hlen;
    if (alen <= 0 || act[0] != (u8)47) { kw_url[p] = (u8)47; p = p + 1; }
    if (alen > 0) { buf_copy((u8*)((int)kw_url + p), act, alen); p = p + alen; }
    kw_url[p] = (u8)63; p = p + 1;
    buf_copy((u8*)((int)kw_url + p), name, nlen); p = p + nlen;
    kw_url[p] = (u8)61; p = p + 1;
    let i = 0;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if (i >= vlen || p >= 94) { kw_url_len = p; return; }
        let ch = val[i];
        if (ch == (u8)32) { kw_url[p] = (u8)43; } else { kw_url[p] = ch; }
        p = p + 1;
        i = i + 1;
    }
    k_warn_limit("kweb_qurl");
}

void kweb_hist_push() {
    if (kw_url_len <= 0) { return; }
    if (kw_hist_pos >= 0 && kw_hist_len[kw_hist_pos] == kw_url_len) {
        if (buf_eq_buf((u8*)((int)kw_hist + kw_hist_pos * 256), kw_url_len, kw_url, kw_url_len)) { return; }
    }
    let nxt = kw_hist_pos + 1;
    if (nxt >= 8) { nxt = 7; }
    buf_copy((u8*)((int)kw_hist + nxt * 256), kw_url, kw_url_len);
    kw_hist_len[nxt] = kw_url_len;
    kw_hist_pos = nxt;
    kw_hist_cnt = nxt + 1;
}

int kweb_fetch_once() {
    if (buf_starts_with(kw_url, kw_url_len, "https://")) {
        buf_copy(kw_path, (u8*)"/proxy?url=", 11);
        let ulen = kw_url_len;
        if (ulen > 240) { ulen = 240; }
        buf_copy((u8*)((int)kw_path + 11), kw_url, ulen);
        kweb_set_status("Fetching HTTPS via gateway...");
        let cid = ramfs_find((u8*)"/etc/kpkg.conf", 14);
        if (cid >= 0 && ramfs_dlen[cid] > 0) {
            let cp = ramfs_slot_ptr(cid);
            let cl = ramfs_dlen[cid];
            if (cl > 0 && (cp[cl - 1] == (u8)10 || cp[cl - 1] == (u8)13)) { cl = cl - 1; }
            return http_get_port(cp, cl, 80, kw_path, 11 + ulen);
        }
        return http_get_port((u8*)"pkg.krumpy.xyz", 14, 80, kw_path, 11 + ulen);
    }
    let u = kw_url;
    let ulen = kw_url_len;
    if (buf_starts_with(u, ulen, "http://")) { u = (u8*)((int)u + 7); ulen = ulen - 7; }
    let sl = kweb_find_char(u, ulen, (u8)47);
    let hlen = ulen;
    let plen = 1;
    kw_path[0] = (u8)47;
    if (sl >= 0) {
        hlen = sl;
        plen = ulen - sl;
        if (plen > 248) { plen = 248; }
        buf_copy(kw_path, (u8*)((int)u + sl), plen);
    }
    if (hlen > 63) { hlen = 63; }
    buf_copy(kw_host, u, hlen);
    kw_host_len = hlen;
    kweb_set_status("Loading...");
    return http_get_port(kw_host, hlen, 80, kw_path, plen);
}

void kweb_navigate_nohist() {
    if (kw_url_len <= 0) { return; }
    if (kweb_find_char(kw_url, kw_url_len, (u8)46) < 0 && kweb_find_char(kw_url, kw_url_len, (u8)47) < 0) {
        buf_copy(kw_inp_val, kw_url, kw_url_len);
        kweb_build_query_url((u8*)"frogfind.com", 12, (u8*)"/", 1, (u8*)"q", 1, kw_inp_val, kw_url_len);
    }
    let n = kweb_fetch_once();
    if (n > 12 && http_buf[9] == (u8)51 && (http_buf[11] == (u8)49 || http_buf[11] == (u8)50)) {
        let ll = http_find_location(http_buf, n, kw_loc_buf, 250);
        if (ll > 0) {
            buf_copy(kw_url, kw_loc_buf, ll);
            kw_url_len = ll;
            n = kweb_fetch_once();
        }
    }
    if (n <= 0) {
        kweb_set_status("Error: fetch failed (check network/host)");
        kweb_clear_page();
        kweb_puts("Could not load page.", 4, 4);
        return;
    }
    let boff = http_body_offset(http_buf, n);
    if (boff < 0) { boff = 0; }
    kweb_parse_html((u8*)((int)http_buf + boff), n - boff);
    kweb_set_status("Loaded page OK");
}

void kweb_navigate() {
    kweb_hist_push();
    kweb_navigate_nohist();
}

void kweb_submit_form() {
    if (kw_host_len <= 0) {
        buf_copy(kw_host, (u8*)"frogfind.com", 12);
        kw_host_len = 12;
    }
    kweb_build_query_url(kw_host, kw_host_len, kw_form_act, kw_form_alen, kw_inp_name, kw_inp_nlen, kw_inp_val, kw_inp_vlen);
    kweb_navigate();
}

void kweb_follow_href(u8* href, int hlen) {
    if (buf_starts_with(href, hlen, "http://") || buf_starts_with(href, hlen, "https://")) {
        let l = hlen;
        if (l > 250) { l = 250; }
        buf_copy(kw_url, href, l);
        kw_url_len = l;
        kweb_navigate();
        return;
    }
    let p = 0;
    buf_copy(kw_url, (u8*)"http://", 7); p = 7;
    buf_copy((u8*)((int)kw_url + p), kw_host, kw_host_len); p = p + kw_host_len;
    if (href[0] != (u8)47) { kw_url[p] = (u8)47; p = p + 1; }
    let cl = hlen;
    if (p + cl > 250) { cl = 250 - p; }
    buf_copy((u8*)((int)kw_url + p), href, cl);
    kw_url_len = p + cl;
    kweb_navigate();
}

void kweb_load_preset(char* url) {
    let l = cstr_len(url);
    if (l > 90) { l = 90; }
    buf_copy(kw_url, (u8*)url, l);
    kw_url_len = l;
    kweb_navigate();
}

void kweb_scroll_by(int delta, int vis_rows) {
    let max_s = kw_row - vis_rows + 1;
    if (max_s < 0) { max_s = 0; }
    kw_scroll = kw_scroll + delta;
    if (kw_scroll < 0) { kw_scroll = 0; }
    if (kw_scroll > max_s) { kw_scroll = max_s; }
}

void kweb_drag_scroll(int y, int h, int my) {
    let vis_rows = (h - 116) / 16;
    if (vis_rows < 3) { vis_rows = 3; }
    let max_s = kw_row - vis_rows + 1;
    if (max_s <= 0) { kw_scroll = 0; return; }
    let top = y + 106;
    let bot = y + h - 42;
    let track = bot - top;
    if (track < 16) { return; }
    let rel = my - top;
    if (rel < 0) { rel = 0; }
    if (rel > track) { rel = track; }
    kw_scroll = (rel * max_s) / track;
    if (kw_scroll > max_s) { kw_scroll = max_s; }
}

void kweb_key(u8 ch) {
    if (ch == (u8)KEY_PGUP || ch == (u8)KEY_UP) { kweb_scroll_by(-4, 14); return; }
    if (ch == (u8)KEY_PGDN || ch == (u8)KEY_DOWN) { kweb_scroll_by(4, 14); return; }
    if (kw_focus_inp != 0) {
        if (ch == (u8)10) { kweb_submit_form(); return; }
        if (ch == (u8)8 || ch == (u8)127) { if (kw_inp_vlen > 0) { kw_inp_vlen = kw_inp_vlen - 1; } return; }
        if (ch == (u8)21) { kw_inp_vlen = 0; return; }
        if (ch >= (u8)32 && ch <= (u8)126 && kw_inp_vlen < 58) { kw_inp_val[kw_inp_vlen] = ch; kw_inp_vlen = kw_inp_vlen + 1; }
        return;
    }
    if (ch == (u8)10) { kweb_navigate(); return; }
    if (ch == (u8)8 || ch == (u8)127) { if (kw_url_len > 0) { kw_url_len = kw_url_len - 1; } return; }
    if (ch == (u8)21) { kw_url_len = 0; return; }
    if (ch >= (u8)32 && ch <= (u8)126 && kw_url_len < 86) { kw_url[kw_url_len] = ch; kw_url_len = kw_url_len + 1; }
}

void kweb_click_page_row(int br, int bc) {
    if (br == kw_inp_row) { kw_focus_inp = 1; return; }
    if (br == kw_sub_row) { kweb_submit_form(); return; }
    let i = 0;
    let steps = 0;
    while (steps < limit_kweb_links()) {
        steps = steps + 1;
        if (i >= kw_link_cnt) { return; }
        if (kw_link_row[i] == br && bc >= kw_link_c0[i] - 1 && bc <= kw_link_c1[i] + 2) {
            kweb_follow_href((u8*)((int)kw_link_href + i * 160), kw_link_hlen[i]);
            return;
        }
        i = i + 1;
    }
    k_warn_limit("kweb_clink");
}

void kweb_click(int x, int y, int w, int h, int mx, int my) {
    if (my >= y + 44 && my < y + 64) {
        if (mx >= x + 8 && mx < x + 30 && kw_hist_pos > 0) {
            kw_hist_pos = kw_hist_pos - 1;
            kw_url_len = kw_hist_len[kw_hist_pos];
            buf_copy(kw_url, (u8*)((int)kw_hist + kw_hist_pos * 256), kw_url_len);
            kweb_navigate_nohist();
            return;
        }
        if (mx >= x + 32 && mx < x + 54 && kw_hist_pos + 1 < kw_hist_cnt) {
            kw_hist_pos = kw_hist_pos + 1;
            kw_url_len = kw_hist_len[kw_hist_pos];
            buf_copy(kw_url, (u8*)((int)kw_hist + kw_hist_pos * 256), kw_url_len);
            kweb_navigate_nohist();
            return;
        }
        if (mx >= x + w - 46 && mx < x + w - 8) { kweb_navigate(); return; }
        kw_focus_inp = 0;
        return;
    }
    if (my >= y + 68 && my < y + 86) {
        if (mx >= x + 8 && mx < x + 104) { kweb_load_preset("http://frogfind.com/"); return; }
        if (mx >= x + 110 && mx < x + 214) { kweb_load_preset("https://nextstep.krumpy.xyz/"); return; }
        if (mx >= x + 220 && mx < x + 324) { kweb_load_preset("10.0.0.73"); return; }
    }
    let vis_rows = (h - 116) / 16;
    if (vis_rows < 3) { vis_rows = 3; }
    if (mx >= x + w - 18 && my >= y + 90 && my < y + h - 24) {
        if (my < y + 108) { kweb_scroll_by(-3, vis_rows); return; }
        if (my >= y + h - 42) { kweb_scroll_by(3, vis_rows); return; }
        kweb_drag_scroll(y, h, my);
        return;
    }
    if (my >= y + 96 && my < y + h - 26 && mx < x + w - 20) {
        let br = kw_scroll + (my - (y + 96)) / 16;
        let bc = (mx - (x + 16)) / 8;
        kweb_click_page_row(br, bc);
    }
}

void kweb_draw_input_box(int x, int y, int r) {
    fb_back_rect(x - 2, y - 2, 260, 14, (u32)0x00FFFFFF);
    let bcol = (u32)0x00888888;
    if (kw_focus_inp != 0 && r == kw_inp_row) { bcol = (u32)0x002255AA; }
    fb_back_outline(x - 2, y - 2, 260, 14, bcol);
    if (r != kw_inp_row) { return; }
    let ix = kterm_draw_str_px(x + 2, y + 1, kw_inp_val, kw_inp_vlen, (u32)0x00141414);
    if (kw_focus_inp != 0) { fb_back_rect(ix + 1, y, 2, 10, (u32)0x002255AA); return; }
    if (kw_inp_vlen == 0) { fb_back_text(x + 4, y + 1, "Click here to type...", (u32)0x00999999, 1); }
}

void kweb_draw_line(int x, int y, int w, int r, int vis_cols) {
    let base = r * KWEB_COLS;
    let kind = (int)kw_lkind[r];
    if (kind == 1) { fb_back_rect(x - 4, y + 14, w - 40, 1, (u32)0x00114488); }
    if (kind == 4) { fb_back_rect(x - 4, y - 2, w - 40, 14, (u32)0x00E4ECF6); }
    if (kind == 2) { kwm_bevel(x - 2, y - 2, 180, 14, (u32)0x00D4C4CC); }
    if (kind == 3) { kweb_draw_input_box(x, y, r); return; }
    if (kind == 5) { fb_back_rect(x - 4, y - 2, w - 40, 16, (u32)0x00EFECE8); fb_back_rect(x - 4, y - 2, 2, 16, (u32)0x008A8682); }
    if (kind == 6) { fb_back_rect(x - 4, y + 6, w - 40, 1, (u32)0x008A8682); return; }
    if (kind == 7) { fb_back_rect(x, y - 2, 3, 16, (u32)0x002255AA); x = x + 10; }
    let sc = 1;
    let step_x = 8;
    if (kind == 1) { sc = 2; step_x = 16; }
    let c = 0;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if (c >= vis_cols || c >= KWEB_COLS || (kind == 1 && c * 2 >= vis_cols)) { return; }
        let ch = kw_lines[base + c];
        if (ch != (u8)32) {
            let cc = kw_ccol[base + c];
            let col = (u32)0x00181A20;
            if (cc == (u8)11) { col = (u32)0x00114488; }
            if (cc == (u8)13) { col = (u32)0x001A55CC; }
            if (cc == (u8)10) { col = (u32)0x001A6633; }
            if (cc == (u8)4) { col = (u32)0x00AA2222; }
            fb_back_char(x + c * step_x, y + 1, ch, col, sc);
            if (cc == (u8)14 && sc == 1) { fb_back_char(x + c * step_x + 1, y + 1, ch, (u32)0x00111111, 1); }
            if (cc == (u8)13 && sc == 1) { fb_back_rect(x + c * step_x, y + 10, 8, 1, (u32)0x001A55CC); }
        }
        c = c + 1;
    }
    k_warn_limit("kweb_dline");
}

void kweb_draw_scrollbar(int sx, int y, int vh, int vis_rows) {
    fb_back_rect(sx, y, 12, vh, (u32)0x00C8C4C0);
    kwm_bevel(sx + 1, y + 1, 10, 14, (u32)0x00D8D4D0);
    fb_back_text(sx + 2, y + 4, "^", (u32)0x00141414, 1);
    kwm_bevel(sx + 1, y + vh - 15, 10, 14, (u32)0x00D8D4D0);
    fb_back_text(sx + 2, y + vh - 12, "v", (u32)0x00141414, 1);
    let track = vh - 34;
    if (track < 16) { return; }
    let tot = kw_row + 1;
    if (tot < vis_rows) { tot = vis_rows; }
    let th = (vis_rows * track) / tot;
    if (th < 14) { th = 14; }
    if (th > track) { th = track; }
    let ty = y + 17;
    if (tot > vis_rows) { ty = ty + (kw_scroll * (track - th)) / (tot - vis_rows); }
    kwm_bevel(sx + 1, ty, 10, th, (u32)0x00EAE6E2);
}

void kweb_draw(int x, int y, int w, int h) {
    kwm_bevel(x + 8, y + 44, 22, 20, (u32)0x00D8D4D0);
    fb_back_text(x + 15, y + 50, "<", (u32)0x00141414, 1);
    kwm_bevel(x + 32, y + 44, 22, 20, (u32)0x00D8D4D0);
    fb_back_text(x + 39, y + 50, ">", (u32)0x00141414, 1);
    fb_back_rect(x + 58, y + 44, w - 110, 20, (u32)0x00FFFFFF);
    let ucol = (u32)0x00444444;
    if (kw_focus_inp == 0) { ucol = (u32)0x002255AA; }
    fb_back_outline(x + 58, y + 44, w - 110, 20, ucol);
    let max_u = (w - 122) / 8;
    if (max_u > kw_url_len) { max_u = kw_url_len; }
    let ux = kterm_draw_str_px(x + 64, y + 50, kw_url, max_u, (u32)0x00141414);
    if (kw_focus_inp == 0) { fb_back_rect(ux + 1, y + 48, 2, 12, (u32)0x002255AA); }
    kwm_bevel(x + w - 46, y + 44, 38, 20, (u32)0x00D4C4CC);
    fb_back_text(x + w - 36, y + 50, "Go", (u32)0x00141414, 1);
    kwm_bevel(x + 8, y + 68, 96, 18, (u32)0x00D4C4CC);
    fb_back_text(x + 18, y + 73, "FrogFind", (u32)0x00141414, 1);
    kwm_bevel(x + 110, y + 68, 104, 18, (u32)0x00D8D4D0);
    fb_back_text(x + 124, y + 73, "nextstep", (u32)0x00141414, 1);
    kwm_bevel(x + 220, y + 68, 104, 18, (u32)0x00D8D4D0);
    fb_back_text(x + 228, y + 73, "pkg.krumpy", (u32)0x00141414, 1);
    let vh = h - 116;
    if (vh < 40) { vh = 40; }
    fb_back_rect(x + 8, y + 90, w - 28, vh, (u32)0x00FAF8F5);
    fb_back_outline(x + 8, y + 90, w - 28, vh, (u32)0x00666360);
    let vis_rows = vh / 16;
    let vis_cols = (w - 40) / 8;
    if (vis_cols >= 40 && vis_cols <= 100) { kw_wrap_cols = vis_cols; }
    kweb_draw_scrollbar(x + w - 18, y + 90, vh, vis_rows);
    fb_back_rect(x + 8, y + h - 24, w - 16, 13, (u32)0x00D8D4D0);
    let _st = kterm_draw_str_px(x + 12, y + h - 21, kw_status, kw_status_len, (u32)0x00333333);
    let r = 0;
    let steps = 0;
    while (steps < limit_line_bytes()) {
        steps = steps + 1;
        if (r >= vis_rows) { return; }
        let br = kw_scroll + r;
        if (br < KWEB_ROWS) { kweb_draw_line(x + 16, y + 96 + r * 16, w, br, vis_cols); }
        r = r + 1;
    }
    k_warn_limit("kweb_draw");
}
