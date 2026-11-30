// SPDX-License-Identifier: MIT
// Full Debian 13 (Trixie) Xfce-Style Windowing Desktop Environment for /dev/fb0
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <sys/stat.h>
#include <time.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/select.h>
#include <linux/fb.h>
#include <linux/input.h>

static int fb_fd = -1;
static uint32_t *fb_mem = NULL;
static uint32_t *backbuf = NULL;
static int fb_w = 568, fb_h = 960, fb_stride = 568 * 4;
static size_t fb_bytes = 0;

static const uint8_t font5x7[95][5] = {
    {0x00,0x00,0x00,0x00,0x00},{0x00,0x00,0x5f,0x00,0x00},{0x00,0x07,0x00,0x07,0x00},{0x14,0x7f,0x14,0x7f,0x14},
    {0x24,0x2a,0x7f,0x2a,0x12},{0x23,0x13,0x08,0x64,0x62},{0x36,0x49,0x55,0x22,0x50},{0x00,0x05,0x03,0x00,0x00},
    {0x00,0x1c,0x22,0x41,0x00},{0x00,0x41,0x22,0x1c,0x00},{0x14,0x08,0x3e,0x08,0x14},{0x08,0x08,0x3e,0x08,0x08},
    {0x00,0x50,0x30,0x00,0x00},{0x08,0x08,0x08,0x08,0x08},{0x00,0x60,0x60,0x00,0x00},{0x20,0x10,0x08,0x04,0x02},
    {0x3e,0x51,0x49,0x45,0x3e},{0x00,0x42,0x7f,0x40,0x00},{0x42,0x61,0x51,0x49,0x46},{0x21,0x41,0x45,0x4b,0x31},
    {0x18,0x14,0x12,0x7f,0x10},{0x27,0x45,0x45,0x45,0x39},{0x3c,0x4a,0x49,0x49,0x30},{0x01,0x71,0x09,0x05,0x03},
    {0x36,0x49,0x49,0x49,0x36},{0x06,0x49,0x49,0x29,0x1e},{0x00,0x36,0x36,0x00,0x00},{0x00,0x56,0x36,0x00,0x00},
    {0x08,0x14,0x22,0x41,0x00},{0x14,0x14,0x14,0x14,0x14},{0x00,0x41,0x22,0x14,0x08},{0x02,0x01,0x51,0x09,0x06},
    {0x32,0x49,0x79,0x41,0x3e},{0x7e,0x11,0x11,0x11,0x7e},{0x7f,0x49,0x49,0x49,0x36},{0x3e,0x41,0x41,0x41,0x22},
    {0x7f,0x41,0x41,0x22,0x1c},{0x7f,0x49,0x49,0x49,0x41},{0x7f,0x09,0x09,0x09,0x01},{0x3e,0x41,0x49,0x49,0x7a},
    {0x7f,0x08,0x08,0x08,0x7f},{0x00,0x41,0x7f,0x41,0x00},{0x20,0x40,0x41,0x3f,0x01},{0x7f,0x08,0x14,0x22,0x41},
    {0x7f,0x40,0x40,0x40,0x40},{0x7f,0x02,0x0c,0x02,0x7f},{0x7f,0x04,0x08,0x10,0x7f},{0x3e,0x41,0x41,0x41,0x3e},
    {0x7f,0x09,0x09,0x09,0x06},{0x3e,0x41,0x51,0x21,0x5e},{0x7f,0x09,0x19,0x29,0x46},{0x46,0x49,0x49,0x49,0x31},
    {0x01,0x01,0x7f,0x01,0x01},{0x3f,0x40,0x40,0x40,0x3f},{0x1f,0x20,0x40,0x20,0x1f},{0x3f,0x40,0x38,0x40,0x3f},
    {0x63,0x14,0x08,0x14,0x63},{0x07,0x08,0x70,0x08,0x07},{0x61,0x51,0x49,0x45,0x43},{0x00,0x7f,0x41,0x41,0x00},
    {0x02,0x04,0x08,0x10,0x20},{0x00,0x41,0x41,0x7f,0x00},{0x04,0x02,0x01,0x02,0x04},{0x40,0x40,0x40,0x40,0x40},
    {0x00,0x01,0x02,0x04,0x00},{0x20,0x54,0x54,0x54,0x78},{0x7f,0x48,0x44,0x44,0x38},{0x38,0x44,0x44,0x44,0x20},
    {0x38,0x44,0x44,0x48,0x7f},{0x38,0x54,0x54,0x54,0x18},{0x08,0x7e,0x09,0x01,0x02},{0x0c,0x52,0x52,0x52,0x3e},
    {0x7f,0x08,0x04,0x04,0x78},{0x00,0x44,0x7d,0x40,0x00},{0x20,0x40,0x44,0x3d,0x00},{0x7f,0x10,0x28,0x44,0x00},
    {0x00,0x41,0x7f,0x40,0x00},{0x7c,0x04,0x18,0x04,0x78},{0x7c,0x08,0x04,0x04,0x78},{0x38,0x44,0x44,0x44,0x38},
    {0x7c,0x14,0x14,0x14,0x08},{0x08,0x14,0x14,0x18,0x7c},{0x7c,0x08,0x04,0x04,0x08},{0x48,0x54,0x54,0x54,0x20},
    {0x04,0x3f,0x44,0x40,0x20},{0x3c,0x40,0x40,0x20,0x7c},{0x1c,0x20,0x40,0x20,0x1c},{0x3c,0x40,0x30,0x40,0x3c},
    {0x44,0x28,0x10,0x28,0x44},{0x0c,0x50,0x50,0x50,0x3c},{0x44,0x64,0x54,0x4c,0x44},{0x00,0x08,0x36,0x41,0x00},
    {0x00,0x00,0x7f,0x00,0x00},{0x00,0x41,0x36,0x08,0x00},{0x10,0x08,0x08,0x10,0x08}
};

static int clip_x0 = 0, clip_y0 = 0, clip_x1 = 568, clip_y1 = 960;

static void reset_clip(void) {
    clip_x0 = 0; clip_y0 = 0; clip_x1 = fb_w; clip_y1 = fb_h;
}

static void set_clip(int x, int y, int w, int h) {
    clip_x0 = x < 0 ? 0 : x;
    clip_y0 = y < 0 ? 0 : y;
    clip_x1 = (x + w > fb_w) ? fb_w : (x + w);
    clip_y1 = (y + h > fb_h) ? fb_h : (y + h);
}

static inline void put_px(int x, int y, uint32_t c) {
    if (x >= clip_x0 && x < clip_x1 && y >= clip_y0 && y < clip_y1) {
        backbuf[y * fb_w + x] = c;
    }
}

static void fill_rect(int x, int y, int w, int h, uint32_t c) {
    int x0 = x < clip_x0 ? clip_x0 : x;
    int y0 = y < clip_y0 ? clip_y0 : y;
    int x1 = (x + w > clip_x1) ? clip_x1 : (x + w);
    int y1 = (y + h > clip_y1) ? clip_y1 : (y + h);
    for (int py = y0; py < y1; py++) {
        uint32_t *row = backbuf + py * fb_w;
        for (int px = x0; px < x1; px++) row[px] = c;
    }
}

static void draw_border(int x, int y, int w, int h, int t, uint32_t c) {
    fill_rect(x, y, w, t, c);
    fill_rect(x, y + h - t, w, t, c);
    fill_rect(x, y, t, h, c);
    fill_rect(x + w - t, y, t, h, c);
}

static void draw_char(int x, int y, char ch, int scale, uint32_t c) {
    if (ch < 32 || ch > 126) ch = '?';
    const uint8_t *glyph = font5x7[ch - 32];
    for (int col = 0; col < 5; col++) {
        uint8_t bits = glyph[col];
        for (int row = 0; row < 7; row++) {
            if (bits & (1 << row)) {
                fill_rect(x + col * scale, y + row * scale, scale, scale, c);
            }
        }
    }
}

static void draw_text(int x, int y, const char *s, int scale, uint32_t c) {
    int cx = x;
    while (*s) {
        if (*s == '\n') {
            y += 9 * scale;
            cx = x;
        } else {
            draw_char(cx, y, *s, scale, c);
            cx += 6 * scale;
        }
        s++;
    }
}

static void draw_button(int x, int y, int w, int h, const char *label, uint32_t bg, uint32_t border, uint32_t fg, int scale) {
    fill_rect(x, y, w, h, bg);
    draw_border(x, y, w, h, 1, border);
    int tw = (int)strlen(label) * 6 * scale;
    int th = 7 * scale;
    draw_text(x + (w - tw) / 2, y + (h - th) / 2, label, scale, fg);
}

enum {
    WIN_FILES = 0,
    WIN_TERM  = 1,
    WIN_TASK  = 2,
    WIN_CALC  = 3,
    WIN_PAINT = 4,
    WIN_2048  = 5,
    WIN_COUNT = 6
};

typedef struct {
    int id;
    const char *title;
    const char *short_title;
    uint32_t accent;
    int x, y, w, h;
    bool open;
    bool minimized;
    bool maximized;
} wm_win_t;

static wm_win_t wins[WIN_COUNT];
static int z_order[WIN_COUNT];
static int z_count = 0;

static bool start_menu_open = false;
static int cursor_x = 280, cursor_y = 400;
static int dragging_win = -1;
static int drag_off_x = 0, drag_off_y = 0;

static void focus_window(int wid) {
    wins[wid].open = true;
    wins[wid].minimized = false;
    int pos = -1;
    for (int i = 0; i < z_count; i++) {
        if (z_order[i] == wid) { pos = i; break; }
    }
    if (pos >= 0) {
        for (int i = pos; i < z_count - 1; i++) z_order[i] = z_order[i + 1];
        z_order[z_count - 1] = wid;
    } else if (z_count < WIN_COUNT) {
        z_order[z_count++] = wid;
    }
}

static int top_visible_window(void) {
    for (int i = z_count - 1; i >= 0; i--) {
        int id = z_order[i];
        if (wins[id].open && !wins[id].minimized) return id;
    }
    return -1;
}

typedef struct {
    char name[64];
    bool is_dir;
    long size;
} fm_entry_t;

static char fm_path[256] = "/home/user";
static fm_entry_t fm_entries[64];
static int fm_count = 0;
static int fm_selected = -1;
static char fm_preview[1024] = "Tap any folder to open it, or tap a file to inspect its contents.";

static void fm_refresh(void) {
    fm_count = 0;
    fm_selected = -1;
    DIR *d = opendir(fm_path);
    if (!d) return;
    struct dirent *de;
    while ((de = readdir(d)) != NULL && fm_count < 64) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char full[512];
        snprintf(full, sizeof(full), "%s/%s", strcmp(fm_path, "/") == 0 ? "" : fm_path, de->d_name);
        struct stat st;
        bool is_d = (de->d_type == DT_DIR);
        long sz = 0;
        if (stat(full, &st) == 0) {
            is_d = S_ISDIR(st.st_mode);
            sz = (long)st.st_size;
        }
        strncpy(fm_entries[fm_count].name, de->d_name, 63);
        fm_entries[fm_count].name[63] = 0;
        fm_entries[fm_count].is_dir = is_d;
        fm_entries[fm_count].size = sz;
        fm_count++;
    }
    closedir(d);
}

static void fm_open_entry(int idx) {
    if (idx < 0 || idx >= fm_count) return;
    fm_selected = idx;
    char full[512];
    snprintf(full, sizeof(full), "%s/%s", strcmp(fm_path, "/") == 0 ? "" : fm_path, fm_entries[idx].name);
    if (fm_entries[idx].is_dir) {
        strncpy(fm_path, full, sizeof(fm_path) - 1);
        snprintf(fm_preview, sizeof(fm_preview), "Opened directory: %s", fm_path);
        fm_refresh();
    } else {
        int fd = open(full, O_RDONLY);
        if (fd >= 0) {
            ssize_t n = read(fd, fm_preview, sizeof(fm_preview) - 1);
            close(fd);
            if (n > 0) {
                fm_preview[n] = 0;
                for (ssize_t i = 0; i < n; i++) {
                    if ((unsigned char)fm_preview[i] < 32 && fm_preview[i] != '\n' && fm_preview[i] != '\t')
                        fm_preview[i] = '.';
                }
            } else {
                snprintf(fm_preview, sizeof(fm_preview), "(Empty file: %s)", full);
            }
        } else {
            snprintf(fm_preview, sizeof(fm_preview), "(Cannot read file: %s)", full);
        }
    }
}

static char term_output[2048] = "";
static const char *term_cmds[6] = {
    "uname -a && cat /etc/debian_version",
    "df -h / /data && free -m",
    "ip -4 addr show eth0 && ping -c 1 10.0.2.2",
    "busybox | head -n 10",
    "ls -la /home/user /usr/local/bin",
    "sysbench-lite"
};
static const char *term_btn_labels[6] = {
    "uname", "df/free", "eth0", "busybox", "ls -la", "bench"
};

static void term_run_cmd(const char *cmd) {
    char full[512];
    snprintf(full, sizeof(full), "export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/lib/kw/bin:/run/kw-lower/bin; %s 2>&1", cmd);
    FILE *fp = popen(full, "r");
    if (!fp) return;
    size_t off = snprintf(term_output, sizeof(term_output), "user@debian:~$ %s\n", cmd);
    while (off + 1 < sizeof(term_output) && fgets(term_output + off, (int)(sizeof(term_output) - off), fp)) {
        off = strlen(term_output);
    }
    pclose(fp);
}

static int mem_total_mb = 512, mem_used_mb = 64;
static double uptime_sec = 0.0;
static int cpu_hist[36] = {14,18,16,22,19,25,16,14,20,24,18,15};
static char proc_list_buf[1024] = "";

static void read_sys_stats(void) {
    FILE *f = fopen("/proc/uptime", "r");
    if (f) { fscanf(f, "%lf", &uptime_sec); fclose(f); }
    f = fopen("/proc/meminfo", "r");
    if (f) {
        char k[64]; long v; char u[32];
        long total = 524288, avail = 440000;
        while (fscanf(f, "%63s %ld %31s", k, &v, u) >= 2) {
            if (strcmp(k, "MemTotal:") == 0) total = v;
            else if (strcmp(k, "MemAvailable:") == 0) avail = v;
        }
        fclose(f);
        mem_total_mb = (int)(total / 1024);
        mem_used_mb = (int)((total - avail) / 1024);
        if (mem_used_mb < 16) mem_used_mb = 42;
    }
    for (int i = 0; i < 35; i++) cpu_hist[i] = cpu_hist[i+1];
    cpu_hist[35] = 10 + (rand() % 28);

    FILE *pf = popen("ps -eo pid,user,stat,comm | head -n 10", "r");
    if (pf) {
        size_t n = fread(proc_list_buf, 1, sizeof(proc_list_buf) - 1, pf);
        proc_list_buf[n] = 0;
        pclose(pf);
    }
}

static double calc_acc = 0, calc_cur = 0;
static char calc_op = 0;
static bool calc_new = true;

#define PAINT_W 300
#define PAINT_H 200
static uint32_t paint_buf[PAINT_W * PAINT_H];
static uint32_t brush_color = 0xFF38BDF8;
static bool paint_inited = false;

static void clear_paint(void) {
    for (int i = 0; i < PAINT_W * PAINT_H; i++) paint_buf[i] = 0xFF090D16;
    paint_inited = true;
}

static int board[4][4];
static int score_2048 = 0;

static void spawn_tile_2048(void) {
    int empty[16][2], n = 0;
    for (int r = 0; r < 4; r++)
        for (int c = 0; c < 4; c++)
            if (board[r][c] == 0) { empty[n][0] = r; empty[n][1] = c; n++; }
    if (n > 0) {
        int pick = rand() % n;
        board[empty[pick][0]][empty[pick][1]] = (rand() % 10 == 0) ? 4 : 2;
    }
}

static void init_2048(void) {
    memset(board, 0, sizeof(board));
    score_2048 = 0;
    spawn_tile_2048();
    spawn_tile_2048();
}

static bool slide_line(int line[4]) {
    int tmp[4] = {0}, p = 0;
    bool moved = false;
    for (int i = 0; i < 4; i++) if (line[i]) tmp[p++] = line[i];
    for (int i = 0; i < 3; i++) {
        if (tmp[i] && tmp[i] == tmp[i+1]) {
            tmp[i] *= 2;
            score_2048 += tmp[i];
            for (int j = i + 1; j < 3; j++) tmp[j] = tmp[j+1];
            tmp[3] = 0;
        }
    }
    for (int i = 0; i < 4; i++) {
        if (line[i] != tmp[i]) moved = true;
        line[i] = tmp[i];
    }
    return moved;
}

static void move_2048(int dir) {
    bool changed = false;
    int line[4];
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            if (dir == 0) line[j] = board[i][j];
            else if (dir == 3) line[j] = board[i][3 - j];
            else if (dir == 1) line[j] = board[j][i];
            else line[j] = board[3 - j][i];
        }
        if (slide_line(line)) changed = true;
        for (int j = 0; j < 4; j++) {
            if (dir == 0) board[i][j] = line[j];
            else if (dir == 3) board[i][3 - j] = line[j];
            else if (dir == 1) board[j][i] = line[j];
            else board[3 - j][i] = line[j];
        }
    }
    if (changed) spawn_tile_2048();
}

static void init_windows(void) {
    int wx = 104;
    int avail_w = fb_w - wx - 8;
    if (avail_w < 300) avail_w = fb_w - 16;

    if (fb_h > fb_w) {
        int half_h = (fb_h - 54) / 2;
        wins[WIN_FILES] = (wm_win_t){ WIN_FILES, "Thunar File Manager", "Files", 0xFF10B981, wx, 40, avail_w, half_h - 4, true, false, false };
        wins[WIN_TERM]  = (wm_win_t){ WIN_TERM,  "Xfce Terminal", "Terminal", 0xFF38BDF8, wx, 42 + half_h, avail_w, half_h - 4, true, false, false };
    } else {
        int ww = (avail_w > 560) ? 560 : avail_w;
        int wh = (fb_h - 84 > 400) ? 400 : (fb_h - 84);
        wins[WIN_FILES] = (wm_win_t){ WIN_FILES, "Thunar File Manager", "Files", 0xFF10B981, wx, 42, ww, wh, true, false, false };
        wins[WIN_TERM]  = (wm_win_t){ WIN_TERM,  "Xfce Terminal", "Terminal", 0xFF38BDF8, wx + 20, 62, ww, wh, true, false, false };
    }
    wins[WIN_TASK]  = (wm_win_t){ WIN_TASK,  "Task Manager", "Tasks", 0xFFF59E0B, wx, 56, avail_w, 360, false, false, false };
    wins[WIN_CALC]  = (wm_win_t){ WIN_CALC,  "Galculator", "Calc", 0xFF3B82F6, wx + 16, 70, avail_w - 24, 340, false, false, false };
    wins[WIN_PAINT] = (wm_win_t){ WIN_PAINT, "Pixel Paint Studio", "Paint", 0xFF8B5CF6, wx, 64, avail_w, 290, false, false, false };
    wins[WIN_2048]  = (wm_win_t){ WIN_2048,  "2048 Puzzle", "2048", 0xFFF43F5E, wx, 68, avail_w, 310, false, false, false };

    z_count = 0;
    focus_window(WIN_TERM);
    focus_window(WIN_FILES);
}

static void draw_single_window(wm_win_t *w, bool is_focused) {
    reset_clip();
    int wx = w->maximized ? 0 : w->x;
    int wy = w->maximized ? 32 : w->y;
    int ww = w->maximized ? fb_w : w->w;
    int wh = w->maximized ? (fb_h - 36) : w->h;

    if (!w->maximized) {
        fill_rect(wx + 4, wy + 4, ww, wh, 0xFF04070D);
    }

    fill_rect(wx, wy, ww, wh, 0xFF0F172A);
    uint32_t border_col = is_focused ? w->accent : 0xFF334155;
    draw_border(wx, wy, ww, wh, 2, border_col);
    fill_rect(wx + 2, wy + 2, ww - 4, 30, is_focused ? 0xFF1E293B : 0xFF131C2E);
    fill_rect(wx + 2, wy + 32, ww - 4, 1, border_col);

    fill_rect(wx + 8, wy + 9, 10, 16, w->accent);
    draw_text(wx + 24, wy + 10, w->title, 2, is_focused ? 0xFFF8FAFC : 0xFF94A3B8);

    int bx_close = wx + ww - 36;
    int bx_max   = wx + ww - 70;
    int bx_min   = wx + ww - 104;
    draw_button(bx_min,   wy + 5, 30, 22, "_", 0xFF334155, 0xFF475569, 0xFFE2E8F0, 2);
    draw_button(bx_max,   wy + 5, 30, 22, "O", 0xFF334155, 0xFF475569, 0xFFE2E8F0, 2);
    draw_button(bx_close, wy + 5, 30, 22, "X", 0xFFDC2626, 0xFFF87171, 0xFFFFFFFF, 2);

    int cx = wx + 4, cy = wy + 34, cw = ww - 8, ch = wh - 38;
    set_clip(cx, cy, cw, ch);

    if (w->id == WIN_FILES) {
        fill_rect(cx, cy, cw, 32, 0xFF162032);
        const char *bms[5] = { ".. Up", "~ Home", "/ Root", "/etc", "/data" };
        int bw = (cw - 12) / 5;
        for (int i = 0; i < 5; i++) {
            draw_button(cx + 4 + i * bw, cy + 3, bw - 4, 26, bms[i], 0xFF1E293B, 0xFF38BDF8, 0xFFE2E8F0, 1);
        }
        char pstr[300];
        snprintf(pstr, sizeof(pstr), "Path: %s (%d items)", fm_path, fm_count);
        draw_text(cx + 6, cy + 38, pstr, 1, 0xFF38BDF8);

        int list_y = cy + 52;
        int row_h = 26;
        int max_rows = (ch - 120) / row_h;
        if (max_rows < 3) max_rows = 3;
        int col_w = (cw - 14) / 2;
        for (int i = 0; i < fm_count && i < max_rows * 2; i++) {
            int col = i / max_rows;
            int row = i % max_rows;
            int rx = cx + 4 + col * (col_w + 4);
            int ry = list_y + row * row_h;
            uint32_t rbg = (fm_selected == i) ? 0xFF2563EB : ((row % 2 == 0) ? 0xFF131C2E : 0xFF0F172A);
            fill_rect(rx, ry, col_w, row_h - 2, rbg);
            draw_border(rx, ry, col_w, row_h - 2, 1, 0xFF1E293B);
            fill_rect(rx + 4, ry + 5, 10, 14, fm_entries[i].is_dir ? 0xFFFBBF24 : 0xFF38BDF8);
            char item_lbl[36];
            snprintf(item_lbl, sizeof(item_lbl), "%s%s", fm_entries[i].name, fm_entries[i].is_dir ? "/" : "");
            item_lbl[24] = 0;
            draw_text(rx + 18, ry + 8, item_lbl, 1, fm_entries[i].is_dir ? 0xFFFDE68A : 0xFFE2E8F0);
        }

        int py = cy + ch - 64;
        fill_rect(cx + 4, py, cw - 8, 60, 0xFF090D16);
        draw_border(cx + 4, py, cw - 8, 60, 1, 0xFF334155);
        draw_text(cx + 8, py + 6, fm_preview, 1, 0xFF34D399);
    } else if (w->id == WIN_TERM) {
        fill_rect(cx, cy, cw, 32, 0xFF162032);
        int bw = (cw - 10) / 6;
        for (int i = 0; i < 6; i++) {
            draw_button(cx + 4 + i * bw, cy + 3, bw - 3, 26, term_btn_labels[i], 0xFF1E293B, 0xFF38BDF8, 0xFF38BDF8, 1);
        }
        fill_rect(cx + 4, cy + 36, cw - 8, ch - 40, 0xFF06090F);
        draw_border(cx + 4, cy + 36, cw - 8, ch - 40, 1, 0xFF1E293B);
        draw_text(cx + 8, cy + 44, term_output, 1, 0xFF34D399);
    } else if (w->id == WIN_TASK) {
        char info[128];
        snprintf(info, sizeof(info), "Up: %.0fs | RAM: %d/%dMB | eth0: 10.0.2.15", uptime_sec, mem_used_mb, mem_total_mb);
        draw_text(cx + 8, cy + 10, info, 1, 0xFF38BDF8);

        fill_rect(cx + 8, cy + 28, cw - 16, 16, 0xFF1E293B);
        int mw = ((cw - 20) * mem_used_mb) / (mem_total_mb > 0 ? mem_total_mb : 512);
        fill_rect(cx + 10, cy + 30, mw, 12, 0xFF10B981);

        fill_rect(cx + 8, cy + 52, cw - 16, 70, 0xFF090D16);
        draw_border(cx + 8, cy + 52, cw - 16, 70, 1, 0xFF334155);
        int bw = (cw - 24) / 36;
        if (bw < 2) bw = 2;
        for (int i = 0; i < 36; i++) {
            int bh = (cpu_hist[i] * 60) / 45;
            if (bh > 64) bh = 64;
            fill_rect(cx + 12 + i * bw, cy + 118 - bh, bw - 1, bh, 0xFF3B82F6);
        }

        fill_rect(cx + 8, cy + 130, cw - 16, ch - 136, 0xFF090D16);
        draw_border(cx + 8, cy + 130, cw - 16, ch - 136, 1, 0xFF1E293B);
        draw_text(cx + 12, cy + 136, proc_list_buf, 1, 0xFFE2E8F0);
    } else if (w->id == WIN_CALC) {
        fill_rect(cx + 10, cy + 8, cw - 20, 42, 0xFF090D16);
        draw_border(cx + 10, cy + 8, cw - 20, 42, 2, 0xFF38BDF8);
        char disp[64];
        snprintf(disp, sizeof(disp), "%.8g", calc_cur);
        draw_text(cx + 20, cy + 18, disp, 3, 0xFF34D399);

        const char *btns[16] = { "7","8","9","/","4","5","6","*","1","2","3","-","C","0","=","+" };
        int bw = (cw - 32) / 4;
        int bh = (ch - 66) / 4;
        for (int r = 0; r < 4; r++) {
            for (int c = 0; c < 4; c++) {
                int bx = cx + 10 + c * (bw + 4);
                int by = cy + 58 + r * (bh + 4);
                draw_button(bx, by, bw, bh, btns[r * 4 + c], (c == 3) ? 0xFF2563EB : 0xFF1E293B, 0xFF475569, 0xFFFFFFFF, 2);
            }
        }
    } else if (w->id == WIN_PAINT) {
        if (!paint_inited) clear_paint();
        int px0 = cx + 8, py0 = cy + 8;
        for (int y = 0; y < PAINT_H; y++) {
            for (int x = 0; x < PAINT_W; x++) {
                put_px(px0 + x, py0 + y, paint_buf[y * PAINT_W + x]);
            }
        }
        draw_border(px0, py0, PAINT_W, PAINT_H, 2, 0xFF475569);
        uint32_t pal[5] = { 0xFF38BDF8, 0xFF34D399, 0xFFFBBF24, 0xFFF43F5E, 0xFFFFFFFF };
        for (int i = 0; i < 5; i++) {
            fill_rect(px0 + PAINT_W + 10, py0 + i * 32, 72, 26, pal[i]);
            if (brush_color == pal[i]) draw_border(px0 + PAINT_W + 8, py0 + i * 32 - 2, 76, 30, 2, 0xFFFFFFFF);
        }
        draw_button(px0 + PAINT_W + 10, py0 + 168, 72, 32, "CLEAR", 0xFFDC2626, 0xFFF87171, 0xFFFFFFFF, 1);
    } else if (w->id == WIN_2048) {
        char sc[64];
        snprintf(sc, sizeof(sc), "Score: %d", score_2048);
        draw_text(cx + 250, cy + 12, sc, 2, 0xFFFBBF24);

        int gx = cx + 8, gy = cy + 8;
        fill_rect(gx, gy, 232, 232, 0xFF1E293B);
        for (int r = 0; r < 4; r++) {
            for (int c = 0; c < 4; c++) {
                int v = board[r][c];
                int tx = gx + 8 + c * 56;
                int ty = gy + 8 + r * 56;
                uint32_t tc = v == 0 ? 0xFF0F172A : (v <= 4 ? 0xFF334155 : (v <= 16 ? 0xFFD97706 : 0xFF10B981));
                fill_rect(tx, ty, 50, 50, tc);
                if (v > 0) {
                    char ns[16];
                    snprintf(ns, sizeof(ns), "%d", v);
                    draw_text(tx + 12, ty + 18, ns, 2, 0xFFFFFFFF);
                }
            }
        }
        int dx = cx + 248, dy = cy + 44;
        draw_button(dx + 52, dy,      60, 40, "UP",    0xFF2563EB, 0xFF60A5FA, 0xFFFFFFFF, 2);
        draw_button(dx,      dy + 46, 60, 40, "LEFT",  0xFF2563EB, 0xFF60A5FA, 0xFFFFFFFF, 2);
        draw_button(dx + 104,dy + 46, 60, 40, "RIGHT", 0xFF2563EB, 0xFF60A5FA, 0xFFFFFFFF, 2);
        draw_button(dx + 52, dy + 92, 60, 40, "DOWN",  0xFF2563EB, 0xFF60A5FA, 0xFFFFFFFF, 2);
        draw_button(dx + 20, dy + 144,124, 34, "RESET", 0xFF10B981, 0xFF34D399, 0xFF090D16, 2);
    }

    reset_clip();
}

static void render_desktop(void) {
    reset_clip();
    for (int y = 0; y < fb_h; y++) {
        uint32_t r = 11 + (y * 14) / fb_h;
        uint32_t g = 24 + (y * 36) / fb_h;
        uint32_t b = 48 + (y * 64) / fb_h;
        uint32_t col = 0xFF000000U | (r << 16) | (g << 8) | b;
        uint32_t *row = backbuf + y * fb_w;
        for (int x = 0; x < fb_w; x++) row[x] = col;
    }

    const char *desk_labels[WIN_COUNT] = { "Files", "Terminal", "Tasks", "Calc", "Paint", "2048" };
    for (int i = 0; i < WIN_COUNT; i++) {
        int ix = 8, iy = 42 + i * 74;
        if (iy + 64 > fb_h - 10) break;
        fill_rect(ix, iy, 88, 64, 0xFF0F172A);
        draw_border(ix, iy, 88, 64, 1, wins[i].open ? wins[i].accent : 0xFF334155);
        fill_rect(ix + 27, iy + 8, 34, 26, wins[i].accent);
        char badge[4] = { desk_labels[i][0], 0 };
        draw_text(ix + 39, iy + 14, badge, 2, 0xFF090D16);
        int tw = (int)strlen(desk_labels[i]) * 6;
        draw_text(ix + (88 - tw) / 2, iy + 44, desk_labels[i], 1, 0xFFF8FAFC);
    }

    int top_id = top_visible_window();
    for (int i = 0; i < z_count; i++) {
        int wid = z_order[i];
        if (wins[wid].open && !wins[wid].minimized) {
            draw_single_window(&wins[wid], wid == top_id);
        }
    }

    fill_rect(0, 0, fb_w, 32, 0xFF090D16);
    fill_rect(0, 31, fb_w, 1, 0xFF334155);

    draw_button(4, 3, 136, 26, "Applications", start_menu_open ? 0xFF2563EB : 0xFF1E293B, 0xFF38BDF8, 0xFFFFFFFF, 2);

    int tx = 146;
    for (int i = 0; i < WIN_COUNT; i++) {
        if (!wins[i].open) continue;
        if (tx + 72 > fb_w - 150) break;
        bool is_top = (i == top_id && !wins[i].minimized);
        draw_button(tx, 3, 68, 26, wins[i].short_title,
                    is_top ? 0xFF2563EB : (wins[i].minimized ? 0xFF0F172A : 0xFF1E293B),
                    wins[i].accent, 0xFFF8FAFC, 1);
        tx += 72;
    }

    draw_button(fb_w - 144, 3, 64, 26, "Desktop", 0xFF1E293B, 0xFF475569, 0xFFFBBF24, 1);
    time_t now = time(NULL);
    struct tm *tm_info = localtime(&now);
    char clk[32];
    snprintf(clk, sizeof(clk), "%02d:%02d",
             tm_info ? tm_info->tm_hour : 12,
             tm_info ? tm_info->tm_min : 0);
    draw_text(fb_w - 70, 9, clk, 2, 0xFF38BDF8);

    if (start_menu_open) {
        int mx = 4, my = 32, mw = 230, mh = (WIN_COUNT + 1) * 36 + 12;
        fill_rect(mx, my, mw, mh, 0xFF0F172A);
        draw_border(mx, my, mw, mh, 2, 0xFF38BDF8);
        const char *menu_items[WIN_COUNT + 1] = {
            "Thunar File Manager",
            "Xfce Terminal",
            "System Task Manager",
            "Galculator",
            "Pixel Paint Studio",
            "2048 Desktop Game",
            "Show Clean Desktop"
        };
        for (int i = 0; i <= WIN_COUNT; i++) {
            int iy = my + 6 + i * 36;
            fill_rect(mx + 6, iy, mw - 12, 32, 0xFF1E293B);
            draw_border(mx + 6, iy, mw - 12, 32, 1, 0xFF334155);
            uint32_t badge_c = (i < WIN_COUNT) ? wins[i].accent : 0xFFFBBF24;
            fill_rect(mx + 12, iy + 6, 10, 20, badge_c);
            draw_text(mx + 30, iy + 11, menu_items[i], 1, 0xFFF8FAFC);
        }
    }

    for (int dy = 0; dy < 14; dy++) {
        int span = (dy < 10) ? dy : (14 - dy);
        for (int dx = 0; dx <= span; dx++) {
            uint32_t cc = (dx == 0 || dx == span || dy == 13) ? 0xFF000000 : 0xFFFFFFFF;
            put_px(cursor_x + dx, cursor_y + dy, cc);
        }
    }

    for (int y = 0; y < fb_h; y++) {
        memcpy((uint8_t *)fb_mem + y * fb_stride, backbuf + y * fb_w, fb_w * 4);
    }
}

static void handle_window_content_click(wm_win_t *w, int x, int y, bool is_drag) {
    int wx = w->maximized ? 0 : w->x;
    int wy = w->maximized ? 32 : w->y;
    int ww = w->maximized ? fb_w : w->w;
    int wh = w->maximized ? (fb_h - 36) : w->h;
    int cx = wx + 4, cy = wy + 34, cw = ww - 8, ch = wh - 38;

    if (w->id == WIN_FILES && !is_drag) {
        int bw = (cw - 12) / 5;
        if (y >= cy + 3 && y <= cy + 29) {
            int idx = (x - (cx + 4)) / bw;
            if (idx == 0) {
                char *slash = strrchr(fm_path, '/');
                if (slash && slash != fm_path) *slash = 0;
                else strcpy(fm_path, "/");
                fm_refresh();
            } else if (idx == 1) { strcpy(fm_path, "/home/user"); fm_refresh(); }
            else if (idx == 2) { strcpy(fm_path, "/"); fm_refresh(); }
            else if (idx == 3) { strcpy(fm_path, "/etc"); fm_refresh(); }
            else if (idx == 4) { strcpy(fm_path, "/data"); fm_refresh(); }
            return;
        }
        int list_y = cy + 52;
        int row_h = 26;
        int max_rows = (ch - 120) / row_h;
        if (max_rows < 3) max_rows = 3;
        int col_w = (cw - 14) / 2;
        if (y >= list_y && y < list_y + max_rows * row_h) {
            int row = (y - list_y) / row_h;
            int col = (x >= cx + 4 + col_w + 4) ? 1 : 0;
            int idx = col * max_rows + row;
            if (idx >= 0 && idx < fm_count) {
                fm_open_entry(idx);
            }
        }
    } else if (w->id == WIN_TERM && !is_drag) {
        if (y >= cy + 3 && y <= cy + 29) {
            int bw = (cw - 10) / 6;
            int idx = (x - (cx + 4)) / bw;
            if (idx >= 0 && idx < 6) {
                term_run_cmd(term_cmds[idx]);
            }
        }
    } else if (w->id == WIN_CALC && !is_drag) {
        const char *btns[16] = { "7","8","9","/","4","5","6","*","1","2","3","-","C","0","=","+" };
        int bw = (cw - 32) / 4;
        int bh = (ch - 66) / 4;
        for (int r = 0; r < 4; r++) {
            for (int c = 0; c < 4; c++) {
                int bx = cx + 10 + c * (bw + 4);
                int by = cy + 58 + r * (bh + 4);
                if (x >= bx && x <= bx + bw && y >= by && y <= by + bh) {
                    char ch_btn = btns[r * 4 + c][0];
                    if (ch_btn >= '0' && ch_btn <= '9') {
                        if (calc_new) { calc_cur = ch_btn - '0'; calc_new = false; }
                        else calc_cur = calc_cur * 10 + (ch_btn - '0');
                    } else if (ch_btn == 'C') {
                        calc_acc = 0; calc_cur = 0; calc_op = 0; calc_new = true;
                    } else if (ch_btn == '=') {
                        if (calc_op == '+') calc_cur = calc_acc + calc_cur;
                        else if (calc_op == '-') calc_cur = calc_acc - calc_cur;
                        else if (calc_op == '*') calc_cur = calc_acc * calc_cur;
                        else if (calc_op == '/' && calc_cur != 0) calc_cur = calc_acc / calc_cur;
                        calc_op = 0; calc_new = true;
                    } else {
                        calc_acc = calc_cur; calc_op = ch_btn; calc_new = true;
                    }
                }
            }
        }
    } else if (w->id == WIN_PAINT) {
        if (!paint_inited) clear_paint();
        int px0 = cx + 8, py0 = cy + 8;
        if (x >= px0 && x < px0 + PAINT_W && y >= py0 && y < py0 + PAINT_H) {
            int lx = x - px0, ly = y - py0;
            for (int dy = -4; dy <= 4; dy++) {
                for (int dx = -4; dx <= 4; dx++) {
                    if (dx*dx + dy*dy <= 16) {
                        int nx = lx + dx, ny = ly + dy;
                        if (nx >= 0 && nx < PAINT_W && ny >= 0 && ny < PAINT_H)
                            paint_buf[ny * PAINT_W + nx] = brush_color;
                    }
                }
            }
        } else if (!is_drag && x >= px0 + PAINT_W + 10 && x <= px0 + PAINT_W + 82) {
            uint32_t pal[5] = { 0xFF38BDF8, 0xFF34D399, 0xFFFBBF24, 0xFFF43F5E, 0xFFFFFFFF };
            for (int i = 0; i < 5; i++) {
                if (y >= py0 + i * 32 && y <= py0 + i * 32 + 26) brush_color = pal[i];
            }
            if (y >= py0 + 168 && y <= py0 + 200) clear_paint();
        }
    } else if (w->id == WIN_2048 && !is_drag) {
        int dx = cx + 248, dy = cy + 44;
        if (x >= dx + 52 && x <= dx + 112 && y >= dy && y <= dy + 40) move_2048(1);
        else if (x >= dx && x <= dx + 60 && y >= dy + 46 && y <= dy + 86) move_2048(0);
        else if (x >= dx + 104 && x <= dx + 164 && y >= dy + 46 && y <= dy + 86) move_2048(3);
        else if (x >= dx + 52 && x <= dx + 112 && y >= dy + 92 && y <= dy + 132) move_2048(2);
        else if (x >= dx + 20 && x <= dx + 144 && y >= dy + 144 && y <= dy + 178) init_2048();
    }
}

static void on_pointer_down(int x, int y) {
    cursor_x = x;
    cursor_y = y;
    dragging_win = -1;

    if (y < 32) {
        if (x >= 4 && x <= 140) {
            start_menu_open = !start_menu_open;
            return;
        }
        start_menu_open = false;
        if (x >= fb_w - 144 && x <= fb_w - 80) {
            bool any_vis = (top_visible_window() >= 0);
            for (int i = 0; i < WIN_COUNT; i++) {
                if (wins[i].open) wins[i].minimized = any_vis;
            }
            return;
        }
        int tx = 146;
        for (int i = 0; i < WIN_COUNT; i++) {
            if (!wins[i].open) continue;
            if (tx + 72 > fb_w - 150) break;
            if (x >= tx && x <= tx + 68) {
                if (top_visible_window() == i && !wins[i].minimized) {
                    wins[i].minimized = true;
                } else {
                    focus_window(i);
                }
                return;
            }
            tx += 72;
        }
        return;
    }

    if (start_menu_open) {
        int mx = 4, my = 32, mw = 230, mh = (WIN_COUNT + 1) * 36 + 12;
        start_menu_open = false;
        if (x >= mx && x <= mx + mw && y >= my && y <= my + mh) {
            int idx = (y - (my + 6)) / 36;
            if (idx >= 0 && idx < WIN_COUNT) {
                focus_window(idx);
            } else if (idx == WIN_COUNT) {
                for (int i = 0; i < WIN_COUNT; i++) wins[i].minimized = true;
            }
            return;
        }
    }

    for (int zi = z_count - 1; zi >= 0; zi--) {
        int wid = z_order[zi];
        wm_win_t *w = &wins[wid];
        if (!w->open || w->minimized) continue;
        int wx = w->maximized ? 0 : w->x;
        int wy = w->maximized ? 32 : w->y;
        int ww = w->maximized ? fb_w : w->w;
        int wh = w->maximized ? (fb_h - 36) : w->h;

        if (x >= wx && x <= wx + ww && y >= wy && y <= wy + wh) {
            focus_window(wid);
            if (y <= wy + 34) {
                int bx_close = wx + ww - 36;
                int bx_max   = wx + ww - 70;
                int bx_min   = wx + ww - 104;
                if (x >= bx_close && x <= bx_close + 32) {
                    w->open = false;
                } else if (x >= bx_max && x <= bx_max + 32) {
                    w->maximized = !w->maximized;
                } else if (x >= bx_min && x <= bx_min + 32) {
                    w->minimized = true;
                } else if (!w->maximized) {
                    dragging_win = wid;
                    drag_off_x = x - w->x;
                    drag_off_y = y - w->y;
                }
                return;
            }
            handle_window_content_click(w, x, y, false);
            return;
        }
    }

    if (x >= 8 && x <= 96) {
        for (int i = 0; i < WIN_COUNT; i++) {
            int iy = 42 + i * 74;
            if (y >= iy && y <= iy + 64) {
                focus_window(i);
                return;
            }
        }
    }
}

static void on_pointer_move(int x, int y, bool btn_down) {
    cursor_x = x;
    cursor_y = y;
    if (!btn_down) {
        dragging_win = -1;
        return;
    }
    if (dragging_win >= 0 && dragging_win < WIN_COUNT) {
        wm_win_t *w = &wins[dragging_win];
        int nx = x - drag_off_x;
        int ny = y - drag_off_y;
        if (nx < 0) nx = 0;
        if (ny < 32) ny = 32;
        if (nx + w->w > fb_w) nx = fb_w - w->w;
        if (ny + 36 > fb_h) ny = fb_h - 36;
        w->x = nx;
        w->y = ny;
        return;
    }
    int top_id = top_visible_window();
    if (top_id == WIN_PAINT) {
        handle_window_content_click(&wins[WIN_PAINT], x, y, true);
    }
}

int main(int argc, char **argv) {
    srand((unsigned)time(NULL));
    init_2048();

    fb_fd = open("/dev/fb0", O_RDWR);
    if (fb_fd < 0) {
        perror("open /dev/fb0");
        return 1;
    }

    struct fb_var_screeninfo vinfo;
    struct fb_fix_screeninfo finfo;
    if (ioctl(fb_fd, FBIOGET_VSCREENINFO, &vinfo) == 0 && vinfo.xres > 0 && vinfo.yres > 0) {
        fb_w = vinfo.xres;
        fb_h = vinfo.yres;
    }
    if (ioctl(fb_fd, FBIOGET_FSCREENINFO, &finfo) == 0 && finfo.line_length > 0) {
        fb_stride = finfo.line_length;
    } else {
        fb_stride = fb_w * 4;
    }

    fb_bytes = (size_t)fb_stride * fb_h;
    fb_mem = (uint32_t *)mmap(NULL, fb_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fb_fd, 0);
    if (fb_mem == MAP_FAILED) {
        perror("mmap /dev/fb0");
        close(fb_fd);
        return 1;
    }
    backbuf = (uint32_t *)calloc((size_t)fb_w * fb_h, sizeof(uint32_t));

    init_windows();
    fm_refresh();
    term_run_cmd("uname -a && free -m && df -h / /data");
    read_sys_stats();
    render_desktop();

    int ev_kbd = open("/dev/input/event0", O_RDONLY | O_NONBLOCK);
    int ev_abs = open("/dev/input/event2", O_RDONLY | O_NONBLOCK);

    int abs_x = fb_w / 2, abs_y = fb_h / 2;
    bool btn_down = false;
    uint64_t tick = 0;

    while (1) {
        fd_set rfds;
        FD_ZERO(&rfds);
        int maxfd = -1;
        if (ev_kbd >= 0) { FD_SET(ev_kbd, &rfds); if (ev_kbd > maxfd) maxfd = ev_kbd; }
        if (ev_abs >= 0) { FD_SET(ev_abs, &rfds); if (ev_abs > maxfd) maxfd = ev_abs; }

        struct timeval tv = { .tv_sec = 0, .tv_usec = 100000 };
        int ready = select(maxfd + 1, &rfds, NULL, NULL, &tv);
        bool dirty = false;

        if (ready > 0) {
            struct input_event ev;
            if (ev_abs >= 0 && FD_ISSET(ev_abs, &rfds)) {
                bool pos_changed = false;
                while (read(ev_abs, &ev, sizeof(ev)) == sizeof(ev)) {
                    if (ev.type == EV_ABS) {
                        if (ev.code == ABS_X) {
                            abs_x = (int)(((int64_t)ev.value * fb_w) / 32768LL);
                            if (abs_x < 0) abs_x = 0;
                            if (abs_x >= fb_w) abs_x = fb_w - 1;
                            pos_changed = true;
                        } else if (ev.code == ABS_Y) {
                            abs_y = (int)(((int64_t)ev.value * fb_h) / 32768LL);
                            if (abs_y < 0) abs_y = 0;
                            if (abs_y >= fb_h) abs_y = fb_h - 1;
                            pos_changed = true;
                        }
                    } else if (ev.type == EV_KEY && ev.code == BTN_LEFT) {
                        btn_down = (ev.value != 0);
                        if (btn_down) {
                            on_pointer_down(abs_x, abs_y);
                        } else {
                            dragging_win = -1;
                        }
                        dirty = true;
                    } else if (ev.type == EV_SYN && ev.code == SYN_REPORT) {
                        if (pos_changed) {
                            on_pointer_move(abs_x, abs_y, btn_down);
                            pos_changed = false;
                            dirty = true;
                        }
                    }
                }
            }
            if (ev_kbd >= 0 && FD_ISSET(ev_kbd, &rfds)) {
                while (read(ev_kbd, &ev, sizeof(ev)) == sizeof(ev)) {
                    if (ev.type == EV_KEY && ev.value == 1) {
                        if (ev.code == 105) { move_2048(0); dirty = true; }
                        else if (ev.code == 103) { move_2048(1); dirty = true; }
                        else if (ev.code == 108) { move_2048(2); dirty = true; }
                        else if (ev.code == 106) { move_2048(3); dirty = true; }
                    }
                }
            }
        }

        tick++;
        if (tick % 10 == 0) {
            read_sys_stats();
            dirty = true;
        }
        if (dirty) {
            render_desktop();
        }
    }
    return 0;
}
