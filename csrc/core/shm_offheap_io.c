/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H8: Direct C11 Off-Heap Striped TCP + Hardware OpenSSL 3 AES-256-GCM
 * AEAD Data Lanes (`csrc/core/shm_offheap_io.c`).
 *
 * Pure POSIX C11 (`pthread`, `writev`, `recv`, `dlopen`). Zero Gambit GC heap
 * allocations on the data path; OpenSSL 3 `EVP_aes_256_gcm()` resolved lazily
 * via `dlopen` so `verify-portable-c11` links with `-lpthread -lm` only.
 */

#if defined(__APPLE__) && !defined(_DARWIN_C_SOURCE)
#define _DARWIN_C_SOURCE 1
#endif
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE 1
#endif

#include "kont_shm_offheap_io.h"
#include "shm_evp_loader.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sched.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <time.h>
#include <unistd.h>

#define KONT_OH_SOCK_BUF_BYTES (4 * 1024 * 1024)
#define KONT_OH_TXQ_CAP        1024u

int32_t kont_offheap_aead_available(void) {
    pthread_once(&g_evp_once, kont_init_evp_once);
    return g_evp.ready ? 1 : 0;
}

uint32_t kont_offheap_aead_version_num(void) {
    pthread_once(&g_evp_once, kont_init_evp_once);
    return g_evp.ready ? g_evp.version_u32 : 0u;
}

static kont_evp_ctx_t *init_rx_evp_ctx(const uint8_t key32[KONT_OH_KEY_BYTES]) {
    if (!kont_offheap_aead_available()) {
        return NULL;
    }
    kont_evp_ctx_t *ctx = g_evp.ctx_new();
    if (!ctx) {
        return NULL;
    }
    if (g_evp.dec_init(ctx, g_evp.aes_256_gcm(), NULL, NULL, NULL) != 1 ||
        g_evp.ctrl(ctx, KONT_EVP_CTRL_GCM_SET_IVLEN, KONT_OH_NONCE_BYTES, NULL) != 1 ||
        g_evp.dec_init(ctx, NULL, NULL, key32, NULL) != 1) {
        g_evp.ctx_free(ctx);
        return NULL;
    }
    return ctx;
}

/* --- Socket I/O helpers (100% off-heap, zero GC exposure) --- */

static void tune_socket(int fd) {
    int one = 1;
    int bsz = KONT_OH_SOCK_BUF_BYTES;
    (void)setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    (void)setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &bsz, sizeof(bsz));
    (void)setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bsz, sizeof(bsz));
#ifdef SO_NOSIGPIPE
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
}

static int writev_all(int fd, struct iovec *iov, int iovcnt) {
    while (iovcnt > 0) {
        ssize_t n = writev(fd, iov, iovcnt);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            return 0;
        }
        if (n == 0) {
            return 0;
        }
        size_t rem = (size_t)n;
        while (iovcnt > 0 && rem >= iov->iov_len) {
            rem -= iov->iov_len;
            ++iov;
            --iovcnt;
        }
        if (iovcnt > 0 && rem > 0u) {
            iov->iov_base = (uint8_t *)iov->iov_base + rem;
            iov->iov_len -= rem;
        }
    }
    return 1;
}

static int connect_all(int fd, const struct sockaddr *sa, socklen_t slen) {
    if (connect(fd, sa, slen) == 0) return 1;
    if (errno != EINTR && errno != EINPROGRESS) return 0;
    struct pollfd pfd = { fd, POLLOUT, 0 };
    for (;;) {
        int pr = poll(&pfd, 1, 5000);
        if (pr < 0 && errno == EINTR) continue;
        if (pr <= 0) return 0;
        int err = 0; socklen_t elen = sizeof(err);
        return (getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &elen) == 0 && err == 0) ? 1 : 0;
    }
}

static int recv_all(int fd, uint8_t *dst, size_t len) {
    size_t got = 0u;
    while (got < len) {
        ssize_t n = recv(fd, dst + got, len - got, MSG_WAITALL);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            return 0;
        }
        if (n == 0) {
            return 0;
        }
        got += (size_t)n;
    }
    return 1;
}

static struct timespec make_abs_deadline(uint32_t timeout_ms) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    uint64_t ns = (uint64_t)tv.tv_usec * 1000ULL + (uint64_t)(timeout_ms % 1000u) * 1000000ULL;
    struct timespec ts;
    ts.tv_sec = tv.tv_sec + (time_t)(timeout_ms / 1000u) + (time_t)(ns / 1000000000ULL);
    ts.tv_nsec = (long)(ns % 1000000000ULL);
    return ts;
}

/* --- Lever H8 Server: K independent off-heap pthread RX lanes --- */

typedef struct oh_srv_lane {
    kont_offheap_server_t *srv;
    uint32_t               lane_id;
    int                    listen_fd;
    _Atomic int            conn_fd;
    uint16_t               port;
    pthread_t              th;
    int                    started;
} oh_srv_lane_t;

struct kont_offheap_server {
    kont_shm_ring_t *dst_ring;
    uint32_t         n_lanes;
    uint8_t          key32[KONT_OH_KEY_BYTES];
    int32_t          require_aead;
    int32_t          require_0ulp;
    int32_t          auto_recycle_rx;
    _Atomic int      stop;
    _Atomic uint64_t recv_slabs;
    _Atomic uint64_t recv_bytes;
    _Atomic uint64_t auth_failures;
    _Atomic uint64_t digest_failures;
    _Atomic uint64_t io_errors;
    _Atomic uint32_t waiters;
    pthread_mutex_t  wait_mu;
    pthread_cond_t   wait_cv;
    oh_srv_lane_t    lanes[KONT_OH_MAX_LANES];
};

static void *srv_lane_worker(void *arg) {
    oh_srv_lane_t *ln = (oh_srv_lane_t *)arg;
    kont_offheap_server_t *srv = ln->srv;
    kont_evp_ctx_t *ctx = NULL;
    /* Least-privilege: raw lanes (`require_aead == 0`) perform zero EVP init! */
    if (kont_oh_rx_needs_evp(srv->require_aead, 0)) {
        ctx = init_rx_evp_ctx(srv->key32);
    }
    uint32_t slot_cap = kont_shm_ring_slot_bytes(srv->dst_ring);

    while (!atomic_load_explicit(&srv->stop, memory_order_acquire)) {
        struct pollfd pfd;
        pfd.fd = ln->listen_fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int pr = poll(&pfd, 1, 10);
        if (pr == 0) {
            continue;
        }
        if (pr < 0) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        if ((pfd.revents & (POLLNVAL | POLLERR | POLLHUP)) != 0 ||
            atomic_load_explicit(&srv->stop, memory_order_acquire)) {
            break;
        }
        int cfd = accept(ln->listen_fd, NULL, NULL);
        if (cfd < 0) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        tune_socket(cfd);
        atomic_store_explicit(&ln->conn_fd, cfd, memory_order_release);
        uint64_t expected_seq = 0ULL;
        uint8_t hdr[KONT_OH_HDR_BYTES];
        uint8_t tag[KONT_OH_TAG_BYTES];
        uint8_t nonce[KONT_OH_NONCE_BYTES];

        while (!atomic_load_explicit(&srv->stop, memory_order_acquire)) {
            if (!recv_all(cfd, hdr, KONT_OH_HDR_BYTES)) {
                break;
            }
            uint32_t magic = kont_oh_read_u32_be(hdr);
            uint16_t flags = kont_oh_read_u16_be(hdr + 4);
            uint16_t lid   = kont_oh_read_u16_be(hdr + 6);
            uint32_t sid   = kont_oh_read_u32_be(hdr + 8);
            uint32_t bidx  = kont_oh_read_u32_be(hdr + 12);
            uint32_t plen  = kont_oh_read_u32_be(hdr + 16);
            uint16_t dir   = kont_oh_read_u16_be(hdr + 20);
            uint64_t seq   = kont_oh_read_u64_be(hdr + 24);
            uint64_t dig   = kont_oh_read_u64_be(hdr + 40);

            int is_aead = ((flags & KONT_OH_FLAG_AEAD_GCM) != 0u) ? 1 : 0;
            if (magic != KONT_OH_MAGIC || lid != (uint16_t)ln->lane_id ||
                plen > slot_cap || (srv->require_aead && !is_aead) ||
                !kont_oh_accept_seq(&expected_seq, seq)) {
                atomic_fetch_add_explicit(&srv->auth_failures, 1ULL, memory_order_relaxed);
                break;
            }

            uint32_t sl = 0u;
            uint64_t ep = 0ULL;
            while (!kont_shm_ring_acquire_write(srv->dst_ring, &sl, &ep)) {
                if (atomic_load_explicit(&srv->stop, memory_order_acquire)) {
                    goto close_conn;
                }
                sched_yield();
            }
            uint8_t *dst = kont_shm_ring_slot_ptr(srv->dst_ring, sl);
            if ((plen > 0u && !recv_all(cfd, dst, (size_t)plen)) ||
                (is_aead && !recv_all(cfd, tag, KONT_OH_TAG_BYTES))) {
                kont_shm_ring_abort_write(srv->dst_ring, sl, ep);
                atomic_fetch_add_explicit(&srv->io_errors, 1ULL, memory_order_relaxed);
                break;
            }

            int32_t tag_ok = 1;
            if (!ctx && kont_oh_rx_needs_evp(srv->require_aead, is_aead)) {
                ctx = init_rx_evp_ctx(srv->key32);
            }
            int32_t crypto_ok = (ctx != NULL) ? 1 : 0;
            if (is_aead) {
                tag_ok = 0;
                if (ctx) {
                    kont_oh_pack_nonce96(nonce, lid, dir, seq);
                    int outl = 0;
                    int finl = 0;
                    uint8_t dummy[16];
                    if (g_evp.dec_init(ctx, NULL, NULL, NULL, nonce) == 1 &&
                        g_evp.dec_upd(ctx, NULL, &outl, hdr, (int)KONT_OH_HDR_BYTES) == 1 &&
                        (plen == 0u || g_evp.dec_upd(ctx, dst, &outl, dst, (int)plen) == 1) &&
                        g_evp.ctrl(ctx, KONT_EVP_CTRL_GCM_SET_TAG, KONT_OH_TAG_BYTES, tag) == 1 &&
                        g_evp.dec_fin(ctx, dummy, &finl) == 1) {
                        tag_ok = 1;
                    }
                }
            }

            int32_t dig_ok = 1;
            if (srv->require_0ulp && tag_ok) {
                uint64_t got_dig = kont_shm_digest64_bytes(dst, (size_t)plen);
                if (got_dig != dig) {
                    dig_ok = 0;
                }
            }

            if (!kont_oh_rx_should_seal(srv->require_aead || is_aead, crypto_ok, tag_ok, dig_ok)) {
                kont_shm_ring_abort_write(srv->dst_ring, sl, ep);
                if (!tag_ok || !crypto_ok) {
                    atomic_fetch_add_explicit(&srv->auth_failures, 1ULL, memory_order_relaxed);
                } else {
                    atomic_fetch_add_explicit(&srv->digest_failures, 1ULL, memory_order_relaxed);
                }
                break;
            }

            uint64_t sealed_dig = 0ULL;
            if (!kont_shm_ring_seal_raw(srv->dst_ring, sl, ep, plen, sid, bidx, 0, &sealed_dig)) {
                kont_shm_ring_abort_write(srv->dst_ring, sl, ep);
                break;
            }
            if (srv->auto_recycle_rx) {
                kont_shm_ring_try_recycle(srv->dst_ring, sl);
            }
            atomic_fetch_add_explicit(&srv->recv_bytes, (uint64_t)plen, memory_order_relaxed);
            (void)atomic_fetch_add_explicit(&srv->recv_slabs, 1ULL, memory_order_seq_cst);
            if (atomic_load_explicit(&srv->waiters, memory_order_seq_cst) > 0u) {
                pthread_mutex_lock(&srv->wait_mu);
                pthread_cond_broadcast(&srv->wait_cv);
                pthread_mutex_unlock(&srv->wait_mu);
            }
        }
    close_conn:
        atomic_store_explicit(&ln->conn_fd, -1, memory_order_release);
        close(cfd);
    }

    if (ctx) {
        g_evp.ctx_free(ctx);
    }
    return NULL;
}

kont_offheap_server_t *kont_offheap_server_create(const char *bind_ip, uint32_t n_lanes,
                                                  kont_shm_ring_t *dst_ring,
                                                  const uint8_t key32[KONT_OH_KEY_BYTES],
                                                  int32_t require_aead, int32_t require_0ulp,
                                                  int32_t auto_recycle_rx) {
    if (!bind_ip || !dst_ring || n_lanes == 0u || n_lanes > KONT_OH_MAX_LANES) {
        return NULL;
    }
    if (require_aead && (!key32 || !kont_offheap_aead_available())) {
        return NULL;
    }
    kont_offheap_server_t *srv = (kont_offheap_server_t *)calloc(1u, sizeof(*srv));
    if (!srv) {
        return NULL;
    }
    srv->dst_ring = dst_ring;
    srv->n_lanes = n_lanes;
    if (key32) {
        memcpy(srv->key32, key32, KONT_OH_KEY_BYTES);
    }
    srv->require_aead = require_aead ? 1 : 0;
    srv->require_0ulp = require_0ulp ? 1 : 0;
    srv->auto_recycle_rx = auto_recycle_rx ? 1 : 0;
    atomic_init(&srv->stop, 0);
    atomic_init(&srv->recv_slabs, 0ULL);
    atomic_init(&srv->recv_bytes, 0ULL);
    atomic_init(&srv->auth_failures, 0ULL);
    atomic_init(&srv->digest_failures, 0ULL);
    atomic_init(&srv->io_errors, 0ULL);
    atomic_init(&srv->waiters, 0u);
    pthread_mutex_init(&srv->wait_mu, NULL);
    pthread_cond_init(&srv->wait_cv, NULL);
    for (uint32_t i = 0u; i < n_lanes; ++i) {
        srv->lanes[i].listen_fd = -1;
        atomic_init(&srv->lanes[i].conn_fd, -1);
    }

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = 0;
    if (inet_pton(AF_INET, bind_ip, &sa.sin_addr) != 1) {
        kont_offheap_server_destroy(srv);
        return NULL;
    }
    for (uint32_t i = 0u; i < n_lanes; ++i) {
        int lfd = socket(AF_INET, SOCK_STREAM, 0);
        if (lfd < 0) {
            kont_offheap_server_destroy(srv);
            return NULL;
        }
        int one = 1;
        (void)setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
        if (bind(lfd, (struct sockaddr *)&sa, sizeof(sa)) != 0 || listen(lfd, 8) != 0) {
            close(lfd);
            kont_offheap_server_destroy(srv);
            return NULL;
        }
        struct sockaddr_in bound;
        socklen_t blen = sizeof(bound);
        if (getsockname(lfd, (struct sockaddr *)&bound, &blen) != 0) {
            close(lfd);
            kont_offheap_server_destroy(srv);
            return NULL;
        }
        srv->lanes[i].srv = srv;
        srv->lanes[i].lane_id = i;
        srv->lanes[i].listen_fd = lfd;
        srv->lanes[i].port = ntohs(bound.sin_port);
        if (pthread_create(&srv->lanes[i].th, NULL, srv_lane_worker, &srv->lanes[i]) != 0) {
            kont_offheap_server_destroy(srv);
            return NULL;
        }
        srv->lanes[i].started = 1;
    }
    return srv;
}

uint16_t kont_offheap_server_port(const kont_offheap_server_t *srv, uint32_t lane_idx) {
    return (srv && lane_idx < srv->n_lanes) ? srv->lanes[lane_idx].port : 0u;
}
uint32_t kont_offheap_server_n_lanes(const kont_offheap_server_t *srv) {
    return srv ? srv->n_lanes : 0u;
}

int32_t kont_offheap_server_wait_recv(kont_offheap_server_t *srv, uint64_t target_count,
                                      uint32_t timeout_ms) {
    if (!srv) {
        return 0;
    }
    if (atomic_load_explicit(&srv->recv_slabs, memory_order_acquire) >= target_count) {
        return 1;
    }
    struct timespec dl = make_abs_deadline(timeout_ms);
    pthread_mutex_lock(&srv->wait_mu);
    atomic_fetch_add_explicit(&srv->waiters, 1u, memory_order_seq_cst);
    while (atomic_load_explicit(&srv->recv_slabs, memory_order_seq_cst) < target_count &&
           !atomic_load_explicit(&srv->stop, memory_order_acquire)) {
        if (pthread_cond_timedwait(&srv->wait_cv, &srv->wait_mu, &dl) == ETIMEDOUT) {
            break;
        }
    }
    atomic_fetch_sub_explicit(&srv->waiters, 1u, memory_order_seq_cst);
    pthread_mutex_unlock(&srv->wait_mu);
    return (atomic_load_explicit(&srv->recv_slabs, memory_order_acquire) >= target_count) ? 1 : 0;
}

int32_t kont_offheap_server_stats(const kont_offheap_server_t *srv, uint64_t out5[5]) {
    if (!srv || !out5) {
        return 0;
    }
    out5[0] = atomic_load_explicit(&srv->recv_slabs, memory_order_acquire);
    out5[1] = atomic_load_explicit(&srv->recv_bytes, memory_order_acquire);
    out5[2] = atomic_load_explicit(&srv->auth_failures, memory_order_acquire);
    out5[3] = atomic_load_explicit(&srv->digest_failures, memory_order_acquire);
    out5[4] = atomic_load_explicit(&srv->io_errors, memory_order_acquire);
    return 1;
}

void kont_offheap_server_destroy(kont_offheap_server_t *srv) {
    if (!srv) {
        return;
    }
    atomic_store_explicit(&srv->stop, 1, memory_order_release);
    for (uint32_t i = 0u; i < srv->n_lanes; ++i) {
        int cfd = atomic_load_explicit(&srv->lanes[i].conn_fd, memory_order_acquire);
        if (cfd >= 0) {
            shutdown(cfd, SHUT_RDWR);
        }
    }
    for (uint32_t i = 0u; i < srv->n_lanes; ++i) {
        if (srv->lanes[i].started) {
            pthread_join(srv->lanes[i].th, NULL);
        }
        int lfd = srv->lanes[i].listen_fd;
        if (lfd >= 0) {
            close(lfd);
            srv->lanes[i].listen_fd = -1;
        }
    }
    pthread_mutex_lock(&srv->wait_mu);
    pthread_cond_broadcast(&srv->wait_cv);
    pthread_mutex_unlock(&srv->wait_mu);
    pthread_cond_destroy(&srv->wait_cv);
    pthread_mutex_destroy(&srv->wait_mu);
    memset(srv->key32, 0, KONT_OH_KEY_BYTES);
    free(srv);
}

/* --- Lever H8 Client: K independent off-heap pthread TX lanes --- */

typedef struct oh_tx_job {
    uint64_t epoch;
    uint64_t digest64;
    uint32_t slot_idx;
    uint32_t byte_len;
    uint32_t stream_id;
    uint32_t block_idx;
    int32_t  unpin_mode;
} oh_tx_job_t;

typedef struct oh_cli_lane {
    kont_offheap_client_t *cli;
    uint32_t               lane_id;
    int                    fd;
    uint64_t               seqno;
    pthread_mutex_t        mu;
    pthread_cond_t         cv;
    oh_tx_job_t            q[KONT_OH_TXQ_CAP];
    uint32_t               head;
    uint32_t               tail;
    uint32_t               count;
    pthread_t              th;
    int                    started;
    int                    sync_init;
} oh_cli_lane_t;

struct kont_offheap_client {
    kont_shm_ring_t *src_ring;
    uint32_t         n_lanes;
    uint8_t          key32[KONT_OH_KEY_BYTES];
    int32_t          use_aead;
    int32_t          compute_0ulp;
    _Atomic int      stop;
    _Atomic uint64_t inflight;
    _Atomic uint64_t sent_slabs;
    _Atomic uint64_t sent_bytes;
    _Atomic uint64_t tx_errors;
    _Atomic uint64_t unpinned_slabs;
    pthread_mutex_t  flush_mu;
    pthread_cond_t   flush_cv;
    oh_cli_lane_t    lanes[KONT_OH_MAX_LANES];
};

static void *cli_lane_worker(void *arg) {
    oh_cli_lane_t *ln = (oh_cli_lane_t *)arg;
    kont_offheap_client_t *cli = ln->cli;
    uint32_t slot_cap = kont_shm_ring_slot_bytes(cli->src_ring);
    uint8_t *cbuf = cli->use_aead ? (uint8_t *)malloc((size_t)slot_cap + 16u) : NULL;
    kont_evp_ctx_t *ctx = NULL;
    if (cli->use_aead && g_evp.ready) {
        ctx = g_evp.ctx_new();
        if (ctx) {
            (void)g_evp.enc_init(ctx, g_evp.aes_256_gcm(), NULL, NULL, NULL);
            (void)g_evp.ctrl(ctx, KONT_EVP_CTRL_GCM_SET_IVLEN, KONT_OH_NONCE_BYTES, NULL);
            (void)g_evp.enc_init(ctx, NULL, NULL, cli->key32, NULL);
        }
    }
    uint8_t hdr[KONT_OH_HDR_BYTES];
    uint8_t nonce[KONT_OH_NONCE_BYTES];
    uint8_t tag[KONT_OH_TAG_BYTES];

    for (;;) {
        pthread_mutex_lock(&ln->mu);
        while (ln->count == 0u && !atomic_load_explicit(&cli->stop, memory_order_acquire)) {
            pthread_cond_wait(&ln->cv, &ln->mu);
        }
        if (ln->count == 0u && atomic_load_explicit(&cli->stop, memory_order_acquire)) {
            pthread_mutex_unlock(&ln->mu);
            break;
        }
        oh_tx_job_t job = ln->q[ln->head];
        ln->head = (ln->head + 1u) % KONT_OH_TXQ_CAP;
        --ln->count;
        pthread_cond_signal(&ln->cv);
        pthread_mutex_unlock(&ln->mu);

        const uint8_t *src = kont_shm_ring_slot_ptr(cli->src_ring, job.slot_idx);
        uint64_t dig = job.digest64;
        if (cli->compute_0ulp && dig == 0ULL && src) {
            dig = kont_shm_digest64_bytes(src, (size_t)job.byte_len);
        }
        uint16_t flags = (uint16_t)((cli->use_aead ? KONT_OH_FLAG_AEAD_GCM : 0u) |
                                    ((cli->compute_0ulp || dig != 0ULL) ? KONT_OH_FLAG_AUDIT_CRC64 : 0u));
        uint64_t seq = ln->seqno++;
        kont_oh_write_u32_be(hdr, KONT_OH_MAGIC);
        kont_oh_write_u16_be(hdr + 4, flags);
        kont_oh_write_u16_be(hdr + 6, (uint16_t)ln->lane_id);
        kont_oh_write_u32_be(hdr + 8, job.stream_id);
        kont_oh_write_u32_be(hdr + 12, job.block_idx);
        kont_oh_write_u32_be(hdr + 16, job.byte_len);
        kont_oh_write_u16_be(hdr + 20, KONT_OH_DIR_C2S);
        kont_oh_write_u16_be(hdr + 22, 0u);
        kont_oh_write_u64_be(hdr + 24, seq);
        kont_oh_write_u64_be(hdr + 32, job.epoch);
        kont_oh_write_u64_be(hdr + 40, dig);

        int ok = 0;
        if (src && job.byte_len <= slot_cap) {
            if (cli->use_aead) {
                if (ctx && cbuf) {
                    kont_oh_pack_nonce96(nonce, (uint16_t)ln->lane_id, KONT_OH_DIR_C2S, seq);
                    int outl = 0;
                    int finl = 0;
                    uint8_t dummy[16];
                    if (g_evp.enc_init(ctx, NULL, NULL, NULL, nonce) == 1 &&
                        g_evp.enc_upd(ctx, NULL, &outl, hdr, (int)KONT_OH_HDR_BYTES) == 1 &&
                        (job.byte_len == 0u ||
                         g_evp.enc_upd(ctx, cbuf, &outl, src, (int)job.byte_len) == 1) &&
                        g_evp.enc_fin(ctx, dummy, &finl) == 1 &&
                        g_evp.ctrl(ctx, KONT_EVP_CTRL_GCM_GET_TAG, KONT_OH_TAG_BYTES, tag) == 1) {
                        struct iovec iov[3];
                        int cnt = 0;
                        iov[cnt].iov_base = hdr;  iov[cnt++].iov_len = KONT_OH_HDR_BYTES;
                        if (job.byte_len > 0u) {
                            iov[cnt].iov_base = cbuf; iov[cnt++].iov_len = (size_t)job.byte_len;
                        }
                        iov[cnt].iov_base = tag;  iov[cnt++].iov_len = KONT_OH_TAG_BYTES;
                        ok = writev_all(ln->fd, iov, cnt);
                    }
                }
            } else {
                struct iovec iov[2];
                int cnt = 0;
                iov[cnt].iov_base = hdr; iov[cnt++].iov_len = KONT_OH_HDR_BYTES;
                if (job.byte_len > 0u) {
                    iov[cnt].iov_base = (void *)src; iov[cnt++].iov_len = (size_t)job.byte_len;
                }
                ok = writev_all(ln->fd, iov, cnt);
            }
        }
        /* Unconditional TX pin release on both success and socket error (Lean 4 Thm 7). */
        if (kont_shm_ring_unpin(cli->src_ring, job.slot_idx, job.unpin_mode)) {
            atomic_fetch_add_explicit(&cli->unpinned_slabs, 1ULL, memory_order_relaxed);
        }
        if (ok) {
            atomic_fetch_add_explicit(&cli->sent_slabs, 1ULL, memory_order_relaxed);
            atomic_fetch_add_explicit(&cli->sent_bytes, (uint64_t)job.byte_len, memory_order_relaxed);
        } else {
            atomic_fetch_add_explicit(&cli->tx_errors, 1ULL, memory_order_relaxed);
        }
        if (atomic_fetch_sub_explicit(&cli->inflight, 1ULL, memory_order_acq_rel) == 1ULL) {
            pthread_mutex_lock(&cli->flush_mu);
            pthread_cond_broadcast(&cli->flush_cv);
            pthread_mutex_unlock(&cli->flush_mu);
        }
    }

    if (ctx) {
        g_evp.ctx_free(ctx);
    }
    free(cbuf);
    return NULL;
}

kont_offheap_client_t *kont_offheap_client_connect(const char *host_ip, const uint16_t *ports,
                                                   uint32_t n_lanes, kont_shm_ring_t *src_ring,
                                                   const uint8_t key32[KONT_OH_KEY_BYTES],
                                                   int32_t use_aead, int32_t compute_0ulp) {
    if (!host_ip || !ports || !src_ring || n_lanes == 0u || n_lanes > KONT_OH_MAX_LANES) {
        return NULL;
    }
    if (use_aead && (!key32 || !kont_offheap_aead_available())) {
        return NULL;
    }
    kont_offheap_client_t *cli = (kont_offheap_client_t *)calloc(1u, sizeof(*cli));
    if (!cli) {
        return NULL;
    }
    cli->src_ring = src_ring;
    cli->n_lanes = n_lanes;
    if (key32) {
        memcpy(cli->key32, key32, KONT_OH_KEY_BYTES);
    }
    cli->use_aead = use_aead ? 1 : 0;
    cli->compute_0ulp = compute_0ulp ? 1 : 0;
    atomic_init(&cli->stop, 0);
    atomic_init(&cli->inflight, 0ULL);
    atomic_init(&cli->sent_slabs, 0ULL);
    atomic_init(&cli->sent_bytes, 0ULL);
    atomic_init(&cli->tx_errors, 0ULL);
    atomic_init(&cli->unpinned_slabs, 0ULL);
    pthread_mutex_init(&cli->flush_mu, NULL);
    pthread_cond_init(&cli->flush_cv, NULL);
    for (uint32_t i = 0u; i < n_lanes; ++i) {
        cli->lanes[i].fd = -1;
    }

    for (uint32_t i = 0u; i < n_lanes; ++i) {
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) {
            kont_offheap_client_close(cli);
            return NULL;
        }
        struct sockaddr_in sa;
        memset(&sa, 0, sizeof(sa));
        sa.sin_family = AF_INET;
        sa.sin_port = htons(ports[i]);
        if (inet_pton(AF_INET, host_ip, &sa.sin_addr) != 1 ||
            !connect_all(fd, (struct sockaddr *)&sa, sizeof(sa))) {
            close(fd);
            kont_offheap_client_close(cli);
            return NULL;
        }
        tune_socket(fd);
        oh_cli_lane_t *ln = &cli->lanes[i];
        ln->cli = cli;
        ln->lane_id = i;
        ln->fd = fd;
        pthread_mutex_init(&ln->mu, NULL);
        pthread_cond_init(&ln->cv, NULL);
        ln->sync_init = 1;
        if (pthread_create(&ln->th, NULL, cli_lane_worker, ln) != 0) {
            kont_offheap_client_close(cli);
            return NULL;
        }
        ln->started = 1;
    }
    return cli;
}

int32_t kont_offheap_client_send_batch(kont_offheap_client_t *cli, uint32_t count,
                                       const uint64_t *in_4n, uint32_t stream_id,
                                       int32_t unpin_mode) {
    if (!cli || !in_4n || count == 0u || count > KONT_SHM_MAX_BATCH) {
        return 0;
    }
    uint32_t enq = 0u;
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = in_4n[4u * i];
        uint32_t sl = (uint32_t)(in_4n[4u * i + 1u] >> 32);
        uint32_t bl = (uint32_t)(in_4n[4u * i + 1u] & 0xFFFFFFFFULL);
        uint64_t dg = in_4n[4u * i + 2u];
        uint32_t bi = (uint32_t)in_4n[4u * i + 3u];
        if (!kont_shm_ring_try_pin(cli->src_ring, sl, ep)) {
            continue;
        }
        atomic_fetch_add_explicit(&cli->inflight, 1ULL, memory_order_acq_rel);
        oh_cli_lane_t *ln = &cli->lanes[bi % cli->n_lanes];
        pthread_mutex_lock(&ln->mu);
        while (ln->count == KONT_OH_TXQ_CAP) {
            pthread_cond_wait(&ln->cv, &ln->mu);
        }
        oh_tx_job_t *j = &ln->q[ln->tail];
        j->epoch = ep;
        j->digest64 = dg;
        j->slot_idx = sl;
        j->byte_len = bl;
        j->stream_id = stream_id;
        j->block_idx = bi;
        j->unpin_mode = unpin_mode;
        ln->tail = (ln->tail + 1u) % KONT_OH_TXQ_CAP;
        ++ln->count;
        pthread_cond_signal(&ln->cv);
        pthread_mutex_unlock(&ln->mu);
        ++enq;
    }
    return (int32_t)enq;
}

int32_t kont_offheap_client_flush(kont_offheap_client_t *cli, uint32_t timeout_ms) {
    if (!cli) {
        return 0;
    }
    if (atomic_load_explicit(&cli->inflight, memory_order_acquire) == 0ULL) {
        return 1;
    }
    struct timespec dl = make_abs_deadline(timeout_ms);
    pthread_mutex_lock(&cli->flush_mu);
    while (atomic_load_explicit(&cli->inflight, memory_order_acquire) > 0ULL) {
        if (pthread_cond_timedwait(&cli->flush_cv, &cli->flush_mu, &dl) == ETIMEDOUT) {
            break;
        }
    }
    pthread_mutex_unlock(&cli->flush_mu);
    return (atomic_load_explicit(&cli->inflight, memory_order_acquire) == 0ULL) ? 1 : 0;
}

int32_t kont_offheap_client_stats(const kont_offheap_client_t *cli, uint64_t out4[4]) {
    if (!cli || !out4) {
        return 0;
    }
    out4[0] = atomic_load_explicit(&cli->sent_slabs, memory_order_acquire);
    out4[1] = atomic_load_explicit(&cli->sent_bytes, memory_order_acquire);
    out4[2] = atomic_load_explicit(&cli->tx_errors, memory_order_acquire);
    out4[3] = atomic_load_explicit(&cli->unpinned_slabs, memory_order_acquire);
    return 1;
}

void kont_offheap_client_close(kont_offheap_client_t *cli) {
    if (!cli) {
        return;
    }
    atomic_store_explicit(&cli->stop, 1, memory_order_release);
    for (uint32_t i = 0u; i < cli->n_lanes; ++i) {
        oh_cli_lane_t *ln = &cli->lanes[i];
        if (ln->sync_init) {
            pthread_mutex_lock(&ln->mu);
            pthread_cond_broadcast(&ln->cv);
            pthread_mutex_unlock(&ln->mu);
        }
        if (ln->started) {
            pthread_join(ln->th, NULL);
        }
        if (ln->fd >= 0) {
            close(ln->fd);
            ln->fd = -1;
        }
        if (ln->sync_init) {
            pthread_cond_destroy(&ln->cv);
            pthread_mutex_destroy(&ln->mu);
        }
    }
    pthread_cond_destroy(&cli->flush_cv);
    pthread_mutex_destroy(&cli->flush_mu);
    memset(cli->key32, 0, KONT_OH_KEY_BYTES);
    free(cli);
}
