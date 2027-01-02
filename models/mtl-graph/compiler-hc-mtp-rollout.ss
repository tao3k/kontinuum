;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native HC-MTP Policy Laws, Superstage Fusion Installer, & Cached O(cap)
;;; Multi-Step Rollout Tape Compiler (`models/mtl-graph/compiler-hc-mtp-rollout.ss`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO model hardcodes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/concurrent
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b!
                 tape-record-set-concurrent! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 dag-concurrent-profitable?)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter)

(export
  %mtp-env-fixnum
  %mtp-optimal-shortlist-cap
  %mtp-uma-compile-admissible?
  %mtp-advance-bonus-required?
  %mtp-advance-bonus-count
  %mtp-kv-aligned?
  %mtp-b1-presync-required?
  %mtp-cooldown-stash-next-len
  %mtp-cooldown-catchup-admissible?
  %mtp-sync-b1-pre-action
  %mtp-cooldown-rewind-next-state
  %mtp-batched-cb-count
  %mtp-resolve-decoupled-sidecar-path
  %mtp-resolve-source-kind
  %mtp-optimal-draft-topk
  mtp-install-superstage-fusion!
  mtp-rollout-compile-or-patch!
  mtp-rollout-cache-stats
  mtp-rollout-cache-clear!)

(def (%mtp-env-fixnum (name : :string) (fallback : :fixnum)) => :fixnum
  (let ((s (getenv name #f)))
    (if (string? s)
      (let ((n (string->number s)))
        (if (fixnum? n) (:- n :fixnum) fallback))
      fallback)))

(def (%mtp-optimal-shortlist-cap (override-cap : :fixnum)
                                 (vocab-size : :fixnum)
                                 (over-ram? : :boolean)) => :fixnum
  (let ((v (fxmax 0 vocab-size)))
    (cond
      ((fx>= override-cap 0)
       (if (fx= override-cap 0) 0 (fxmin v (fxmax 64 override-cap))))
      ((or (fx<= v 32768) over-ram?) 0)
      (else (fxmin v 32768)))))

(def (%mtp-uma-compile-admissible? (pre-wired? : :boolean)
                                   (force? : :boolean)
                                   (eff-avail-mib : :fixnum)
                                   (min-avail-mib : :fixnum)) => :boolean
  (or (not pre-wired?) force? (fx>= eff-avail-mib min-avail-mib)))

(def (%mtp-advance-bonus-required? (n-acc : :fixnum) (last-drafted : :fixnum)) => :boolean
  (and (fx> last-drafted 0) (fx> n-acc last-drafted) (fx>= n-acc 2)))

(def (%mtp-advance-bonus-count (n-acc : :fixnum) (last-drafted : :fixnum) (last-slot : :fixnum)) => :fixnum
  (if (%mtp-advance-bonus-required? n-acc last-drafted)
    (let ((extra (fx- n-acc last-drafted)))
      (cond
        ((fx= last-slot (fx- n-acc 1)) extra)
        ((fx= extra 1) 1)
        (else 0)))
    0))

(def (%mtp-kv-aligned? (mtp-base-pos : :fixnum) (main-pos : :fixnum)) => :boolean
  (and (fx>= main-pos 1) (fx= (fx+ mtp-base-pos 1) main-pos)))

(def (%mtp-b1-presync-required? (base-pos : :fixnum) (main-pos : :fixnum)
                                (last-drafted : :fixnum) (max-seq : :fixnum)) => :boolean
  (and (%mtp-kv-aligned? base-pos main-pos)
       (fx= last-drafted 0)
       (fx< (fx+ base-pos 2) max-seq)))

(def (%mtp-cooldown-stash-next-len
       (bp : :fixnum) (mp : :fixnum) (cd-start : :fixnum) (cd-len : :fixnum)
       (cap : :fixnum)) => :fixnum
  (cond
    ((fx<= cap 0) 0)
    ((fx= cd-len 0)
     (if (and (fx>= bp 0) (fx= (fx+ bp 1) mp)) 1 0))
    ((and (fx= cd-start bp)
          (fx= (fx+ (fx+ bp cd-len) 1) mp)
          (fx< cd-len cap))
     (fx+ cd-len 1))
    (else 0)))

(def (%mtp-cooldown-catchup-admissible?
       (bp : :fixnum) (mp : :fixnum) (cd-start : :fixnum) (cd-len : :fixnum)
       (max-seq : :fixnum)) => :boolean
  (and (fx>= bp 0)
       (fx>= cd-len 1)
       (fx= cd-start bp)
       (fx= (fx+ (fx+ bp cd-len) 1) mp)
       (fx< mp max-seq)))

(def (%mtp-sync-b1-pre-action
       (bp : :fixnum) (mp : :fixnum) (dr : :fixnum)
       (cd-start : :fixnum) (cd-len : :fixnum)
       (cap : :fixnum)) => :symbol
  (cond
    ((fx>= cd-len 1)
     (if (and (fx= dr 0)
              (fx> (%mtp-cooldown-stash-next-len bp mp cd-start cd-len cap) 0))
       'append-stash
       'clear-desync))
    ((and (fx= dr 0) (%mtp-kv-aligned? bp mp))
     'sync-aligned)
    (else 'clear-desync)))

(def (%mtp-cooldown-rewind-next-state
       (bp : :fixnum) (target-bp : :fixnum)
       (cd-st : :fixnum) (cd-ln : :fixnum))
  (cond
    ((fx<= target-bp bp)
     (values target-bp 0))
    ((and (fx> cd-ln 0) (fx= cd-st bp) (fx<= target-bp (fx+ bp cd-ln)))
     (values bp (fx- target-bp bp)))
    (else
     (values bp 0))))

(def (%mtp-batched-cb-count (slen : :fixnum) (chunk-cap : :fixnum)) => :fixnum
  (if (fx<= slen 0) 0 (fxquotient (fx+ slen (fx- chunk-cap 1)) chunk-cap)))

(def (%mtp-resolve-decoupled-sidecar-path (primary-path : :string))
  (let ((len (string-length primary-path)))
    (if (fx< len 5)
      #f
      (let* ((slash (let lp ((i (fx- len 1)))
                      (cond ((fx< i 0) -1)
                            ((char=? (string-ref primary-path i) #\/) i)
                            (else (lp (fx- i 1))))))
             (dir   (if (fx>= slash 0) (substring primary-path 0 (fx+ slash 1)) ""))
             (base  (if (fx>= slash 0) (substring primary-path (fx+ slash 1) len) primary-path))
             (blen  (string-length base)))
        (if (and (fx>= blen 5)
                 (string=? (substring base (fx- blen 5) blen) ".gguf")
                 (not (and (fx>= blen 4) (string=? (substring base 0 4) "mtp-"))))
          (string-append dir "mtp-" base)
          #f)))))

(def (%mtp-resolve-source-kind (main-has-nextn? : :boolean) (sidecar-exists? : :boolean)) => :fixnum
  (cond (main-has-nextn? 2) (sidecar-exists? 1) (else 0)))

(def (%mtp-optimal-draft-topk (override-k : :fixnum)
                              (top-k : :fixnum)
                              (_over-ram? : :boolean)) => :fixnum
  (let ((tk (fxmax 1 top-k)))
    (if (fx>= override-k 0)
      (if (fx= override-k 0) 0 (fxmin tk override-k))
      0)))

;; Discover & install `SuperstageFusionRewriter.` once on the MTP tape encoder.
;; Automatically fuses both `HC_POST_INJECT + HC_GROUP_RMSNORM` boundaries per step
;; (`2 * cap` global `b-h4` roundtrips eliminated per speculative rollout wave, `0-ULP` exact).
(def (mtp-install-superstage-fusion! (tenc : graph-tape-encoder))
  (let ((bank (superstage-fusion-bank-discover! tenc)))
    (if (and (superstage-fusion-bank? bank) (superstage-fusion-bank-any-plan? bank))
      (begin
        (superstage-fusion-bank-install-rewriter! tenc bank)
        bank)
      #f)))

;; Identity-keyed (`eq?`/`eq?-hash`) revision-guarded cache of fused `cap`-step MTP
;; rollout tapes: `#(ht rev hits misses)`. Eliminates `cap` template lookups, `cap`
;; tape memcpys, and `cap` bridge-dispatch packs per speculative wave in favor of
;; `O(cap)` in-place `apply-tape-pos-patches!`.
(def +mtp-rollout-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (%mtp-rollout-box (tenc : graph-tape-encoder)) => :vector
  (let ((cur (concurrent-table-ref +mtp-rollout-cache+ tenc #f)))
    (if (vector? cur)
      (:- cur :vector)
      (let ((b (vector (make-hash-table) -1 0 0)))
        (concurrent-table-set! +mtp-rollout-cache+ tenc b)
        b))))

(def (mtp-rollout-cache-clear! (tenc : graph-tape-encoder)) => :void
  (concurrent-table-delete! +mtp-rollout-cache+ tenc)
  (void))

(def (mtp-rollout-cache-stats (tenc : graph-tape-encoder)) => :list
  (let ((b (concurrent-table-ref +mtp-rollout-cache+ tenc #f)))
    (if (vector? b)
      `((rollout-hits . ,(vector-ref b 2))
        (rollout-misses . ,(vector-ref b 3))
        (rollout-entries . ,(hash-length (vector-ref b 0))))
      '((rollout-hits . 0) (rollout-misses . 0) (rollout-entries . 0)))))

(def (%shift-u32-offs (src : :u32vector) (delta : :fixnum)) => :u32vector
  (let* ((n (u32vector-length src))
         (v (make-u32vector n 0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k n) v)
      (u32vector-set! v k (fx+ (u32vector-ref src k) delta)))))

;; Empirical Apple Silicon Metal 3 barrier-density threshold for multi-step `B = 1`
;; MTP rollout: when intra-step Concurrent-DAG saves `< 20%` of barriers, explicit
;; `MTLBarrierScopeBuffers` flushes cost more than the tiny `B = 1` overlap, so
;; zero-barrier Superstage-fused serial execution wins on live silicon.
(def +mtp-rollout-min-dag-save-pct+ 20)

(def (%mtp-step-conc-profitable? (tu8 : :u8vector) (nd : :fixnum)) => :boolean
  (let lp ((k 0) (nbars 0) (ncmp 0))
    (if (fx>= k nd)
      (dag-concurrent-profitable? ncmp nbars +mtp-rollout-min-dag-save-pct+)
      (let ((kind (u8-ref-u32-le tu8 (fxarithmetic-shift-left k 8))))
        (cond
          ((fx= kind 6) (lp (fx+ k 1) (fx+ nbars 1) ncmp))
          ((or (fx= kind 0) (fx= kind 1) (fx= kind 2))
           (lp (fx+ k 1) nbars (fx+ ncmp 1)))
          (else (lp (fx+ k 1) nbars ncmp)))))))

;; Compile or O(cap)-patch a fused `cap`-step single-CB MTP rollout tape.
;; Returns `(values tape-u8 n-dispatches conc? hit?)`.
(def (mtp-rollout-compile-or-patch!
       (tenc : graph-tape-encoder) (nops : :fixnum) (cap : :fixnum)
       (base-p : :fixnum) (dakb : :fixnum) (pso-bridge : :fixnum)
       (h-out : :fixnum) (h-dout : :fixnum) (h-rtk : :fixnum)
       (h-h4 : :fixnum) (h-h4in : :fixnum) (CH : :fixnum))
  (let* ((box  (%mtp-rollout-box tenc))
         (ht   (vector-ref box 0))
         (rev  (fx+ (object-state-revision (graph-tape-encoder-lib-state tenc))
                    (object-state-revision (graph-tape-encoder-tape-state tenc))))
         (rw   (graph-tape-encoder-op-rewriter tenc))
         (ph   (graph-tape-encoder-post-op-hook tenc))
         (ckey (list cap dakb nops pso-bridge h-out h-dout h-rtk h-h4 h-h4in CH
                     (and (*graph-tape-enable-concurrent-dag*) #t)
                     (graph-tape-encoder-shortlist-buf-id tenc)
                     (graph-tape-encoder-shortlist-len tenc)
                     (graph-tape-encoder-moe-verify-count tenc)
                     (and rw (car rw)) (and ph (car ph))
                     (graph-tape-rewriter-subtags tenc))))
    (unless (fx= rev (vector-ref box 1))
      (hash-clear! ht)
      (vector-set! box 1 rev))
    (let ((ent (hash-get ht ckey)))
      (if ent
        (let ((u8   (:- (vector-ref ent 0) :u8vector))
              (nd   (:- (vector-ref ent 1) :fixnum))
              (p0s  (:- (vector-ref ent 2) :vector))
              (p1s  (:- (vector-ref ent 3) :vector))
              (c?   (vector-ref ent 4)))
          (do ((i 0 (fx+ i 1))) ((fx>= i cap))
            (apply-tape-pos-patches! u8 (vector-ref p0s i) (vector-ref p1s i) (fx+ base-p i)))
          (vector-set! box 2 (fx+ (vector-ref box 2) 1))
          (values u8 nd c? #t))
        (let* ((fcap     (fxmax 64 (fx* cap 40)))
               (ftape    (make-u8vector (fx* fcap +dev-disp-bytes+) 0))
               (step-p0s (make-vector cap #f))
               (step-p1s (make-vector cap #f))
               (cur      0)
               (any-c?   #f)
               ;; Check step-0 profitability against Apple Silicon 20% barrier-density law:
               ;; when `< 20%` barriers saved, use zero-barrier serial template (O(1) reuse of `rtpl`).
               (use-dag? (and (*graph-tape-enable-concurrent-dag*)
                              (let-values (((tu0 nd0 _p0 _p1 _sr c0?)
                                            (graph-tape-compile-or-patch-concurrent-range-with-patches!
                                              tenc 0 nops 1 base-p #t dakb)))
                                (and c0? (%mtp-step-conc-profitable? tu0 nd0))))))
          (vector-set! box 3 (fx+ (vector-ref box 3) 1))
          (parameterize ((*graph-tape-enable-concurrent-dag* use-dag?))
            (do ((i 0 (fx+ i 1))) ((fx>= i cap))
              (let-values (((tu8 nd p0v p1v _sr conc?)
                            (graph-tape-compile-or-patch-concurrent-range-with-patches!
                              tenc 0 nops 1 (fx+ base-p i) #t dakb)))
                (when conc? (set! any-c? #t))
                (let* ((extra (if conc? (if (fx< (fx+ i 1) cap) 3 2) 1))
                       (need  (fx+ cur (fx+ nd extra))))
                  (when (fx> need fcap)
                    (let* ((nc (fxmax need (fx* fcap 2)))
                           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
                      (subu8vector-move! ftape 0 (fx* cur +dev-disp-bytes+) nt 0)
                      (set! ftape nt)
                      (set! fcap nc)))
                  (let ((boff (fx* cur +dev-disp-bytes+)))
                    (vector-set! step-p0s i (%shift-u32-offs p0v boff))
                    (vector-set! step-p1s i (%shift-u32-offs p1v boff))
                    (when (fx> nd 0)
                      (subu8vector-move! tu8 0 (fx* nd +dev-disp-bytes+) ftape boff)
                      (set! cur (fx+ cur nd))))
                  (when conc?
                    (pack-gpu-barrier-256b! ftape cur)
                    (set! cur (fx+ cur 1)))
                  (pack-gpu-dispatch-256b!
                    ftape cur +dev-disp-tg+ pso-bridge 1 1 1 256 1 1
                    (list (list 0 h-out) (list 1 h-dout) (list 2 h-rtk)
                          (list 3 h-h4) (list 4 h-h4in))
                    (list (list 5 i) (list 6 (if (fx< (fx+ i 1) cap) 1 0)) (list 7 CH)))
                  (when conc? (tape-record-set-concurrent! ftape cur #t))
                  (set! cur (fx+ cur 1))
                  (when (and conc? (fx< (fx+ i 1) cap))
                    (pack-gpu-barrier-256b! ftape cur)
                    (set! cur (fx+ cur 1)))))))
          (let* ((nb    (fx* cur +dev-disp-bytes+))
                 (exact (make-u8vector nb 0)))
            (subu8vector-move! ftape 0 nb exact 0)
            (hash-put! ht ckey (vector exact cur step-p0s step-p1s any-c?))
            (values exact cur any-c? #f)))))))
