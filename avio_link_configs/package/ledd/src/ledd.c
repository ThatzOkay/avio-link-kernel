/* Freestanding WS2812B daemon for the Carlinkit (i.MX6UL). Data line is
 * GPIO1_IO03 (global GPIO 3), bit-banged through /dev/mem like the stock
 * colorLightDaemon. Reads "RRGGBB on_ms off_ms" from /tmp/led.cmd (off_ms 0 =
 * steady). Usage: ledd [t0h_ns t1h_ns tlow_ns]. No libc: raw ARM EABI syscalls. */
typedef unsigned int u32;
typedef volatile u32 vu32;

static inline long sc(long n, long a, long b, long c, long d, long e, long f) {
    register long r7 __asm__("r7") = n;
    register long r0 __asm__("r0") = a;
    register long r1 __asm__("r1") = b;
    register long r2 __asm__("r2") = c;
    register long r3 __asm__("r3") = d;
    register long r4 __asm__("r4") = e;
    register long r5 __asm__("r5") = f;
    __asm__ volatile("svc 0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2), "r"(r3), "r"(r4), "r"(r5) : "memory");
    return r0;
}
#define SYS_exit 1
#define SYS_read 3
#define SYS_open 5
#define SYS_close 6
#define SYS_nanosleep 162
#define SYS_sched_setscheduler 156
#define SYS_mmap2 192
#define SYS_clock_gettime 263

struct ts { long sec; long nsec; };

static u32 div32(u32 a, u32 b) {
    u32 q = 0, r = 0;
    for (int i = 31; i >= 0; i--) {
        r = (r << 1) | ((a >> i) & 1);
        if (r >= b) { r -= b; q |= 1u << i; }
    }
    return q;
}
static u32 now_ns(void) { struct ts t; sc(SYS_clock_gettime, 1, (long)&t, 0, 0, 0, 0); return (u32)t.sec * 1000000000u + (u32)t.nsec; }
static u32 now_ms(void) { struct ts t; sc(SYS_clock_gettime, 1, (long)&t, 0, 0, 0, 0); return (u32)t.sec * 1000u + (u32)t.nsec / 1000000u; }
static void sleep_us(u32 us) { struct ts t = { us / 1000000, (us % 1000000) * 1000 }; sc(SYS_nanosleep, (long)&t, 0, 0, 0, 0, 0); }

static inline void spin(u32 n) { __asm__ volatile("1: subs %0, %0, #1\n bne 1b" : "+r"(n) : : "cc"); }

static u32 parse_dec(const char *s) { u32 v = 0; while (*s >= '0' && *s <= '9') v = v * 10 + (*s++ - '0'); return v; }
static u32 parse_hex(const char **p) {
    u32 v = 0; const char *s = *p;
    for (;; s++) {
        char c = *s;
        if (c >= '0' && c <= '9') v = v * 16 + (c - '0');
        else if (c >= 'a' && c <= 'f') v = v * 16 + (c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') v = v * 16 + (c - 'A' + 10);
        else break;
    }
    *p = s; return v;
}
static u32 parse_num(const char **p) { u32 v = 0; const char *s = *p; while (*s == ' ') s++; while (*s >= '0' && *s <= '9') v = v * 10 + (*s++ - '0'); *p = s; return v; }

static vu32 *dr;
static void put_dec(u32 v) { char b[12]; int i = 11; b[i] = '\n'; do { b[--i] = '0' + (v % 10); v /= 10; } while (v); sc(4, 1, (long)(b + i), 12 - i, 0, 0, 0); }
static u32 loops0h, loops1h, loopslo0, loopslo1;
static u32 req_t0h, req_t1h, req_tlo0, req_tlo1;

/* Recalibrate spin speed against the monotonic clock. Called before every frame, so a CPU
 * frequency change (cpufreq governor) cannot skew the WS2812B bit timing. */
static void recalc(void) {
    u32 a = now_ns(); spin(60000); u32 b = now_ns();
    u32 ipu = div32(60000u * 1000u, b - a); if (!ipu) ipu = 1;
    /* programmed times include ~60ns store latency; subtract it */
    u32 t0h = req_t0h > 60 ? req_t0h - 60 : 1, t1h = req_t1h > 60 ? req_t1h - 60 : 1;
    u32 tlo0 = req_tlo0 > 60 ? req_tlo0 - 60 : 1, tlo1 = req_tlo1 > 60 ? req_tlo1 - 60 : 1;
    loops0h = div32(t0h * ipu, 1000); loops1h = div32(t1h * ipu, 1000);
    loopslo0 = div32(tlo0 * ipu, 1000); loopslo1 = div32(tlo1 * ipu, 1000);
    if (!loops0h) loops0h = 1; if (!loops1h) loops1h = 1; if (!loopslo0) loopslo0 = 1; if (!loopslo1) loopslo1 = 1;
}
#define PIN (1u << 3)

static void send_grb(u32 grb) {
    u32 base = *dr;
    u32 hi = base | PIN, lo = base & ~PIN;
    for (int i = 23; i >= 0; i--) {
        u32 h = ((grb >> i) & 1) ? loops1h : loops0h;
        *dr = hi; spin(h);
        *dr = lo; spin(((grb >> i) & 1) ? loopslo1 : loopslo0);
    }
    *dr = lo;
    sleep_us(120); /* reset >50us */
}

int cstart_main(int argc, char **argv) {
    u32 t0h = 350, t1h = 750, tlo0 = 800, tlo1 = 450;
    if (argc > 4) { t0h = parse_dec(argv[1]); t1h = parse_dec(argv[2]); tlo0 = parse_dec(argv[3]); tlo1 = parse_dec(argv[4]); }
    u32 prio = 40; sc(SYS_sched_setscheduler, 0, 1, (long)&prio, 0, 0, 0);
    int fd = (int)sc(SYS_open, (long)"/dev/mem", 2 | 0x101000, 0, 0, 0, 0);
    if (fd < 0) return 1;
    long m = sc(SYS_mmap2, 0, 4096, 3, 1, fd, 0x209C);
    if (m < 0 && m > -4096) return 2;
    dr = (vu32 *)m;
    if (argc > 1 && argv[1][0] == 'b') {
        u32 base = *dr, hi = base | PIN, lo = base & ~PIN;
        u32 t0 = now_ns();
        for (int i = 0; i < 20000; i++) { *dr = hi; *dr = lo; }
        u32 t1 = now_ns();
        put_dec(div32(t1 - t0, 40000)); /* ns per store */
        t0 = now_ns(); spin(1u << 18); t1 = now_ns();
        put_dec(div32((t1 - t0), 262)); /* ns per 1000 spin iterations x1 => ps/iter */
        t0 = now_ns(); for (int i = 0; i < 20000; i++) { (void)*dr; } t1 = now_ns();
        put_dec(div32(t1 - t0, 20000)); /* ns per read */
        return 0;
    }
    req_t0h = t0h; req_t1h = t1h; req_tlo0 = tlo0; req_tlo1 = tlo1;
    u32 color = 0, on = 0, off = 0, lastsent = 0xffffffffu, lastframe = 0;
    for (;;) {
        char buf[64]; int n = 0;
        int cf = (int)sc(SYS_open, (long)"/tmp/led.cmd", 0, 0, 0, 0, 0);
        if (cf >= 0) { n = (int)sc(SYS_read, cf, (long)buf, 63, 0, 0, 0); sc(SYS_close, cf, 0, 0, 0, 0, 0); }
        if (n > 0) { buf[n] = 0; const char *p = buf; color = parse_hex(&p); on = parse_num(&p); off = parse_num(&p); }
        u32 shown = color;
        if (off && (on + off)) { u32 ph = now_ms() % (on + off); if (ph >= on) shown = 0; }
        u32 t = now_ms();
        if (shown != lastsent || t - lastframe > 1000) {
            u32 r = (shown >> 16) & 0xff, g = (shown >> 8) & 0xff, bl = shown & 0xff;
            recalc();
            send_grb((g << 16) | (r << 8) | bl);
            lastsent = shown; lastframe = t;
        }
        sleep_us(20000);
    }
}
void cstart(long *sp) { int argc = (int)sp[0]; char **argv = (char **)(sp + 1); long r = cstart_main(argc, argv); sc(SYS_exit, r, 0, 0, 0, 0, 0); for (;;) {} }
