;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Session Masked MIMO `8x8` & Heterogeneous Continuous-Batching
;;; Wave Coalescer (`runtime/wavefront/mimo-wave-coalescer.ss`, RFC-0005 Dim II/III).
;;; Unifies model-blind `min-kv-cap` discovery, `MimoDarkSlotScheduler.` wave admission,
;;; `EntropyTreeGovernor.` exact `BPAT` accounting, bank-sig-keyed `C4RewriterStack`
;;; compile-only prewarm, and heterogeneous `is_tree = 2` (`cb_mode`) mixed prefill+decode
;;; (`K in [1..8]` banked GDN / `K in [1..64]` non-recurrent, Lean Theorems 22-29).
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy mcone-wave-requires-lmhead?)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-spec.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "concurrent-batch-server.ss"
        "mimo-dark-slot-scheduler.ss"
        "banked-gdn-pool.ss"
        "mimo-bulk-suffix-prefill.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :std/sync/atomic)

(export
  +mimo-coalescer-max-streams+
  +mimo-coalescer-max-streams-non-recurrent+
  +mimo-gdn-max-bank-bytes+
  (struct-out mimo-coalesced-report)
  (struct-out mimo-queue-report)
  mimo-discover-min-kv-cap
  mimo-gdn-bank-bytes
  mimo-coalesce-plan-admissible?
  mimo-live-root-reuse-admissible?
  mimo-normalize-gdn-mask
  mimo-release-gdn-pool!
  mimo-coalescer-prewarm-tapes!
  mimo-coalescer-run-continuous-queue!
  mimo-coalescer-run-heterogeneous-sessions!
  MimoWaveCoalescer.)

(def +mimo-coalescer-max-streams+ 8)
(def +mimo-coalescer-max-streams-non-recurrent+ 64) ;; Lean Theorem 28: 0 B bank RAM on pure-attention/MoE models!
(def +mimo-gdn-max-bank-bytes+ 536870912) ;; 512 MiB (Lean Theorem 23)
(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))

(defstruct mimo-coalesced-report
  ((streams           : :fixnum)
   (prefix-len        : :fixnum)
   (lane-stride       : :fixnum)
   (min-kv-cap        : :fixnum)
   (waves-total       : :fixnum)
   (decode-waves      : :fixnum)
   (total-gen-tokens  : :fixnum)
   (elapsed-ms        : :flonum)
   (decode-ms         : :flonum)
   (aggregate-tps     : :flonum)
   (per-stream-tps    : :flonum)
   (bpat-gb           : :flonum)
   (bpat-reduction-x  : :flonum)
   (extra-weight-bytes : :fixnum)
   (nan-count         : :fixnum)
   (stream-tokens     : :vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-coalesced-report)

(defstruct mimo-queue-report
  ((total-requests       : :fixnum)
   (physical-lanes       : :fixnum)
   (prefix-len           : :fixnum)
   (lane-stride          : :fixnum)
   (min-kv-cap           : :fixnum)
   (waves-total          : :fixnum)
   (decode-waves         : :fixnum)
   (total-gen-tokens     : :fixnum)
   (recycled-slots       : :fixnum)
   (trailing-compactions : :fixnum)
   (mean-active-lanes    : :flonum)
   (slot-saturation      : :flonum)
   (recycle-blit-ms      : :flonum)
   (elapsed-ms           : :flonum)
   (decode-ms            : :flonum)
   (aggregate-tps        : :flonum)
   (per-stream-tps       : :flonum)
   (bpat-gb              : :flonum)
   (bpat-reduction-x     : :flonum)
   (extra-weight-bytes   : :fixnum)
   (nan-count            : :fixnum)
   (request-tokens       : :vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-queue-report)

;; Model-blind scan of compiled `gpu-program` to find the tightest physical KV ring
;; capacity across ALL attention layers (e.g., `1024` SWA window on `Gemma-4-26B-A4B`,
;; `max-seq` on pure-global models). Prevents silent SWA wrap aliasing in `cb_mode`!
(def (mimo-discover-min-kv-cap prog) => :fixnum
  (let* ((mseq (:- (gpu-prog-max-seq prog) :fixnum))
         (nops (:- (gpu-prog-op-count prog) :fixnum))
         (meta (make-u32vector 40 0)))
    (let lp ((i 0 :- :fixnum) (best mseq :- :fixnum)) => :fixnum
      (if (fx>= i nops)
        best
        (begin
          (gpu-prog-read-op prog i meta)
          (if (fx= (u32vector-ref meta 0) +mg-op-qkv-prep+)
            (let ((kc (u32vector-ref meta 29))) ;; `u4 = kv_cap`
              (lp (fx+ i 1) (if (and (fx> kc 0) (fx< kc best)) kc best)))
            (lp (fx+ i 1) best)))))))

;; Total GPU bank bytes required for `K` parallel streams on a hybrid GDN model
;; (`n-layers` GDN layers with `nv` value heads of `dk x dk` FP32 state + `n-ch x 4` conv state).
(def (mimo-gdn-bank-bytes (K : :fixnum) (n-layers : :fixnum) (nv : :fixnum)
                          (dk : :fixnum) (n-ch : :fixnum)) => :fixnum
  (* K n-layers (+ (* nv dk dk 4) (* n-ch 4 4))))

;; Fail-closed capacity & architecture admissibility guard (Lean Theorems 22, 23, 25, 26 & 28):
;;   - Pure-attention / MoE (`not has-recurrent?`): `1 <= K <= 64` (`0 B` recurrent bank RAM)
;;   - Banked hybrid GDN (`gdn-banked?`): `1 <= K <= 8` (`<= 408 MiB < 512 MiB` UMA bank cap)
;;   - `P >= 0`, `S >= max-lane-need >= 1`, and `P + K * S <= min-kv-cap`
(def (mimo-coalesce-plan-admissible? (has-recurrent? : :boolean)
                                     (K : :fixnum)
                                     (prefix-len : :fixnum)
                                     (max-lane-need : :fixnum)
                                     (min-kv-cap : :fixnum)
                                     gdn-banked?: (gdn-banked? : :boolean := #f)) => :boolean
  (let ((max-k (if has-recurrent?
                 +mimo-coalescer-max-streams+
                 +mimo-coalescer-max-streams-non-recurrent+)))
    (and (or (not has-recurrent?) gdn-banked?)
         (fx>= K 1) (fx<= K max-k)
         (fx>= prefix-len 0) (fx>= max-lane-need 1)
         (fx<= (fx+ prefix-len (fx* K max-lane-need)) min-kv-cap))))

;; Fail-closed Trigger B Zero-Re-Prefill Live Root KV/GDN Snapshot Reuse Gate
;; (`LiveForkReuseAndQuotientTraceSafety.lean` Theorem 47 & `[RED-NEG 45]`):
;;   - Rejects un-flushed pending R1/CEGAR state (`pending-dirty? = #t`).
;;   - Rejects zero or stale/divergent live GPU position (`gpu-pos != expected-pos`).
;;   - Enforces full MIMO KV / SWA / banked-GDN capacity bounds with `P = expected-pos`.
(def (mimo-live-root-reuse-admissible? (gpu-pos : :fixnum)
                                       (expected-pos : :fixnum)
                                       (pending-dirty? : :boolean)
                                       (has-recurrent? : :boolean)
                                       (K : :fixnum)
                                       (max-lane-need : :fixnum)
                                       (min-kv-cap : :fixnum)
                                       gdn-banked?: (gdn-banked? : :boolean := #f)) => :boolean
  (and (not pending-dirty?)
       (fx> expected-pos 0)
       (fx= gpu-pos expected-pos)
       (mimo-coalesce-plan-admissible?
         has-recurrent? K expected-pos max-lane-need min-kv-cap
         gdn-banked?: gdn-banked?)))

(def (%mimo-gdn-bank-alloc prog (K : :fixnum))
  (let* ((p-conv (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_mimo_b" -1 0 0 0 0))
         (p-rec  (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_mimo_b" -1 0 0 0 0))
         (p-ple  (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_mimo_b" -1 0 0 0 0))
         (nops   (:- (gpu-prog-op-count prog) :fixnum))
         (meta   (make-u32vector 40 0)))
    (if (not (and (fixnum? p-conv) (fx>= p-conv 0) (fixnum? p-rec) (fx>= p-rec 0)))
      #f
      (let lp ((i 0) (specs '()) (tot-bytes 0))
        (cond
          ((fx>= i nops)
           (if (or (null? specs) (> tot-bytes +mimo-gdn-max-bank-bytes+))
             #f
             (let ((cmap (make-hash-table)) (smap (make-hash-table)) (pmap (make-hash-table)))
               (let alloc-lp ((xs (reverse specs)) (alloc '()))
                 (if (null? xs)
                   (vector K p-conv p-rec cmap smap (reverse alloc) tot-bytes p-ple pmap)
                   (let* ((sp (car xs)) (op-i (vector-ref sp 0)) (kind (vector-ref sp 1))
                          (lh (vector-ref sp 2)) (esz (vector-ref sp 3))
                          (bh (gpu-prog-alloc-raw-buf! prog (* K esz) 1)))
                     (if (fx< bh 0)
                       (begin (for-each (lambda (e) (gpu-prog-free-buf! prog (vector-ref e 1))) alloc) #f)
                       (let ((ent (vector lh bh esz)))
                         (cond ((fx= kind +mg-op-gdn-conv-silu+) (hash-put! cmap op-i ent))
                               ((fx= kind +mg-op-ple-gate-conv+) (hash-put! pmap op-i ent))
                               (else (hash-put! smap op-i ent)))
                         (alloc-lp (cdr xs) (cons ent alloc))))))))))
          (else
           (gpu-prog-read-op prog i meta)
           (let ((k (u32vector-ref meta 0)))
             (cond
               ((fx= k +mg-op-ple-gate-conv+)
                (let* ((lh (u32vector-ref meta 4)) (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (or (not (and (fixnum? p-ple) (fx>= p-ple 0))) (fx<= esz 0)) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               ((fx= k +mg-op-gdn-conv-silu+)
                (let* ((lh (u32vector-ref meta 2)) (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (fx<= esz 0) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               ((fx= k +mg-op-gdn-recurrence+)
                (let* ((dk (u32vector-ref meta 27)) (lh (u32vector-ref meta 3)) (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (or (not (fx= dk 128)) (fx<= esz 0)) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               (else (lp (fx+ i 1) specs tot-bytes))))))))))

(def (%mimo-gdn-bank-free! prog bank) => :void
  (when bank
    (for-each (lambda (e) (gpu-prog-free-buf! prog (vector-ref e 1)))
              (vector-ref bank 5)))
  (void))

;; Release any GPU GDN bank held by a session's reusable `BankedGdnPool.`.
(def (mimo-release-gdn-pool! (pool : banked-gdn-pool)) => :void
  (banked-gdn-pool-release! pool %mimo-gdn-bank-free!)
  (void))

;; Broadcast frozen shared-prefix GPU GDN states (`conv_state` + `S_all`) into
;; selected physical lanes `lanes` (`0 <= b < K`) in ONE zero-CPU async GPU blit
;; tape (Lean Theorem 29: never touches active sibling lanes `b' != b`!).
(def (%mimo-gdn-bank-reset-lanes! prog bank lanes) => :flonum
  (if (or (not bank) (null? lanes))
    0.0
    (let* ((t0   (%now-ms))
           (nlan (length lanes))
           (ents (vector-ref bank 5))
           (nd   (fx* nlan (length ents)))
           (tape (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
      (let lp ((xs ents) (idx 0))
        (when (pair? xs)
          (let* ((e   (car xs))
                 (lh  (vector-ref e 0))
                 (bh  (vector-ref e 1))
                 (esz (vector-ref e 2)))
            (let llp ((ls lanes) (k 0))
              (when (pair? ls)
                (let ((b (:- (car ls) :fixnum)))
                  (pack-gpu-blit-copy-256b! tape (fx+ idx k) lh bh esz 0 (* b esz))
                  (llp (cdr ls) (fx+ k 1)))))
            (lp (cdr xs) (fx+ idx nlan)))))
      (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
        (when (fx< tk 0)
          (error "mimo-gdn-bank-reset-lanes!: blit submit failed" tk))
        (gpu-prog-wait-ticket! prog tk)
        (gpu-prog-release-tickets! prog))
      (flmax 0.0 (fl- (%now-ms) t0)))))

(def (%mimo-gdn-bank-broadcast-prefix! prog bank (active-k : :fixnum := 0)) => :void
  (when bank
    (let* ((cap-k (:- (vector-ref bank 0) :fixnum))
           (K     (if (and (fx> active-k 0) (fx< active-k cap-k)) active-k cap-k))
           (lanes (let lp ((b (fx- K 1)) (acc '()))
                    (if (fx< b 0) acc (lp (fx- b 1) (cons b acc))))))
      (%mimo-gdn-bank-reset-lanes! prog bank lanes)))
  (void))

;; Normalize active lane bitmask (`>= eff-k` bits -> 1) so trailing compaction keeps `gdn-m == #xFF`.
(def (mimo-normalize-gdn-mask (amask : :fixnum) (eff-k : :fixnum)) => :fixnum
  (let* ((ek      (fxmax 0 (fxmin 8 eff-k)))
         (low-m   (fxand (fx- (fxarithmetic-shift-left 1 ek) 1) #xFF))
         (hi-ones (fxand (fxnot low-m) #xFF)))
    (fxand (fxior amask hi-ones) #xFF)))

;; Deterministic GPU-buffer-handle signature for banked GDN/PLE rewriter cache keying.
(def (%mimo-gdn-bank-sig bank) => :list
  (map (lambda (e) (vector-ref e 1)) (vector-ref bank 5)))

(def (%mimo-gdn-bank-make-rw-tag (cap-k : :fixnum) prev-tag bank-sig (gdn-mask : :fixnum)) => :list
  (list 'mimo-gdn-bank cap-k prev-tag bank-sig (fxand gdn-mask #xFF)))

(def (%mimo-gdn-bank-install-rewriter! tenc bank mask-box (init-mask : :fixnum := #xFF))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-tg (and prev (car prev)))
         (prev-fn (and prev (cdr prev)))
         (K       (:- (vector-ref bank 0) :fixnum))
         (bsig    (%mimo-gdn-bank-sig bank))
         (p-conv  (:- (vector-ref bank 1) :fixnum))
         (p-rec   (:- (vector-ref bank 2) :fixnum))
         (cmap    (vector-ref bank 3))
         (smap    (vector-ref bank 4))
         (p-ple   (if (fx>= (vector-length bank) 9) (:- (vector-ref bank 7) :fixnum) -1))
         (pmap    (if (fx>= (vector-length bank) 9) (vector-ref bank 8) #f))
         (rt-fn   (graph-tape-encoder-runtime-bufs-fn tenc))
         (rw-fn
          (lambda (i op B emit-tg! rem)
            (let ((kind (u32vector-ref op 0))
                  (col  (graph-tape-encoder-patch-col tenc)))
              (cond
                ((and (fx>= B 1) (fx<= B K) (fx= kind +mg-op-ple-gate-conv+) pmap (fx>= p-ple 0))
                 (let ((ent (hash-get pmap i)) (rb (and rt-fn (rt-fn))))
                   (if (not (and ent rb (fx> (vector-length rb) 1))) 0
                     (let* ((bh (vector-ref ent 1)) (tm-h (%h-dev (vector-ref rb 1)))
                            (am (fxand (atomic-box-ref mask-box) #xFF))
                            (wflg (fxarithmetic-shift-left am 1))
                            (bp (emit-tg! p-ple (u32vector-ref op 26) B 1 256 1 1
                                          `((0 ,(%h-dev (u32vector-ref op 1))) (1 ,(%h-dev (u32vector-ref op 2)))
                                            (2 ,(%h-dev (u32vector-ref op 3))) (3 ,(%h-w (u32vector-ref op 9)))
                                            (4 ,(%h-w (u32vector-ref op 10))) (5 ,(%h-w (u32vector-ref op 11)))
                                            (6 ,(%h-w (u32vector-ref op 12))) (7 ,(%h-dev bh)) (8 ,tm-h))
                                          `((9 ,(u32vector-ref op 25)) (10 ,(u32vector-ref op 26)) (11 ,(u32vector-ref op 27))
                                            (12 ,B) (13 ,(u32vector-ref op 33)) (14 ,(u32vector-ref op 20)) (15 ,wflg)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ bp 12) 1)
                         (tape-patch-record-batch-mul! col (fx+ bp 188) 1))
                       1))))
                ((and (fx>= B 1) (fx<= B K) (fx= kind +mg-op-gdn-conv-silu+))
                 (let ((ent (hash-get cmap i)))
                   (if (not ent) 0
                     (let* ((b0   (u32vector-ref op 1))
                            (bh   (vector-ref ent 1))
                            (w0   (u32vector-ref op 9))
                            (n-ch (u32vector-ref op 25))
                            (qstr (fxquotient (u32vector-ref op 37) 4))
                            (am   (fxand (atomic-box-ref mask-box) #xFF))
                            (wflg (fxarithmetic-shift-left am 1))
                            (bc   (emit-tg! p-conv (%cdiv n-ch 256) B 1 256 1 1
                                            `((0 ,(%h-dev b0)) (1 ,(%h-dev bh)) (2 ,(%h-w w0)))
                                            `((3 ,n-ch) (4 ,qstr) (5 ,B) (6 ,wflg)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ bc 12) 1)
                         (tape-patch-record-batch-mul! col (fx+ bc 184) 1))
                       1))))
                ((and (fx>= B 1) (fx<= B K) (fx= kind +mg-op-gdn-recurrence+))
                 (let ((ent (hash-get smap i)))
                   (if (not ent) 0
                     (let* ((b0  (u32vector-ref op 1))
                            (b1  (u32vector-ref op 2))
                            (bh  (vector-ref ent 1))
                            (b3  (u32vector-ref op 4))
                            (w0  (u32vector-ref op 9))
                            (w1  (u32vector-ref op 10))
                            (w2  (u32vector-ref op 11))
                            (nk  (u32vector-ref op 25))
                            (nv  (u32vector-ref op 26))
                            (dk  (u32vector-ref op 27))
                            (ga  (u32vector-ref op 28))
                            (am  (fxand (atomic-box-ref mask-box) #xFF))
                            (gam (fxior (fxand ga 3) 4 (fxarithmetic-shift-left am 8)))
                            (eps (u32vector-ref op 33))
                            (br  (emit-tg! p-rec nv B 1 512 1 1
                                           `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-w w0))
                                             (3 ,(%h-w w1)) (4 ,(%h-w w2)) (5 ,(%h-dev bh)) (6 ,(%h-dev b3)))
                                           `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,gam) (12 ,eps)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ br 12) 1)
                         (tape-patch-record-batch-mul! col (fx+ br 188) 1))
                       1))))
                (prev-fn (prev-fn i op B emit-tg! rem))
                (else 0))))))
    (graph-tape-set-op-rewriter!
      tenc (%mimo-gdn-bank-make-rw-tag K prev-tg bsig init-mask) rw-fn)
    (vector prev K prev-tg bsig rw-fn)))

(def (%mimo-gdn-bank-restore-rewriter! tenc rw-handle) => :void
  (let ((prev (if (vector? rw-handle) (vector-ref rw-handle 0) rw-handle)))
    (if prev
      (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
      (graph-tape-clear-op-rewriter! tenc)))
  (void))

;; Law 20 Compile-Only `M-Cone` Antichain Wave-Width Pre-Warming (`Theorems PW-3a..3c`):
;; Pre-compiles exact `(save-r=0, gdn-ro=0, run-lm? ∈ {#t, #f})` dispatch tapes for all
;; planned dyadic widths `dyadic-widths` under the live `C4RewriterStack` (and pooled
;; `BankedGdnPool.` `bank-sig` tag on recurrent-GDN models). Executes ZERO GPU compute
;; waves, ZERO dummy decode tokens, and preserves `gpu-prog-pos` identically (`0` KV mutation!).
(def (mimo-coalescer-prewarm-tapes!
       prog tenc (dyadic-widths : :list)
       gdn-pool-opt:        (gdn-pool-opt #f)
       with-decode-mode-fn: (with-mode-fn #f)
       full-splitk?:        (full-splitk? : :boolean := #t)) => :fixnum
  (let ((nops (:- (gpu-prog-op-count prog) :fixnum)))
    (if (or (fx<= nops 0) (null? dyadic-widths))
      0
      (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
             (max-w    (apply fxmax (map (lambda (w) (fxmax 1 (:- w :fixnum))) dyadic-widths)))
             (old-save (gpu-program-wave-save-recur-in? prog))
             (old-ro   (gpu-program-wave-gdn-readonly? prog))
             (run-m    (lambda (rlm? lin? bw pos-h th)
                         (if (procedure? with-mode-fn) (with-mode-fn rlm? lin? bw pos-h th) (th))))
             (compiled 0))
        (let* ((pre-cap (fxmax (if full-splitk? 512 64) (fxmax (gpu-prog-batch-cap prog) max-w)))
               (mh      (let ((m (gpu-program-max-moe-h prog))) (if (fx> m 0) m 4096)))
               (need-mt (if (gpu-program-has-moe? prog) (fx* pre-cap 8 mh 4) 0)))
          (gpu-prog-ensure-batch-capacity! prog pre-cap)
          (when (fx> need-mt (gpu-program-moe-tmp-bytes prog))
            (let ((old (gpu-program-moe-tmp-buf prog)) (nb (gpu-prog-alloc-raw-buf! prog need-mt 1)))
              (set! (gpu-program-moe-tmp-buf prog) nb) (set! (gpu-program-moe-tmp-bytes prog) need-mt)
              (when (fx>= old 0) (gpu-prog-free-buf! prog old)))))
        (let ((rw-hdl #f) (pf-bs '(1 2 4 8 16 32 64)))
          (dynamic-wind
            void
            (lambda ()
              (set! (gpu-program-wave-save-recur-in? prog) #f)
              (set! (gpu-program-wave-gdn-readonly? prog) 0)
              (let ((old-pa (prefill-audit-exact?)))
                (dynamic-wind
                  void
                  (lambda ()
                    (run-m #f #f 64 0
                      (lambda ()
                        (for-each
                          (lambda (pb)
                            (set-prefill-audit-exact! #f)
                            (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops pb 0 #f 0)
                            (set! compiled (fx+ compiled 1))
                            (when full-splitk?
                              (set-prefill-audit-exact! #t)
                              (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops pb 0 #f 0)
                              (set! compiled (fx+ compiled 1))))
                          pf-bs))))
                  (lambda () (set-prefill-audit-exact! old-pa))))
              (for-each
                (lambda (b)
                  (let ((bw (fxmax 1 (:- b :fixnum))))
                    (run-m #t #f bw 256 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 256 #t 0) (set! compiled (fx+ compiled 1))))
                    (when (and full-splitk? (procedure? with-mode-fn))
                      (run-m #t #f bw 1088 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 1088 #t 0) (set! compiled (fx+ compiled 1))))
                      (run-m #t #f bw 1536 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 1536 #t 0) (set! compiled (fx+ compiled 1)))))
                    (when (and (fx= bw 1) (procedure? with-mode-fn))
                      (run-m #t #t 1 256 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops 1 256 #t 0) (set! compiled (fx+ compiled 1)))))))
                dyadic-widths)
              (when (and has-rec? (banked-gdn-pool? gdn-pool-opt) (fx> max-w 1))
                (let-values (((bk _hit?) (banked-gdn-pool-acquire! (:- gdn-pool-opt banked-gdn-pool) prog (fxmin max-w +mimo-coalescer-max-streams+) %mimo-gdn-bank-alloc %mimo-gdn-bank-free!)))
                  (when bk
                    (run-m #f #f 64 0
                      (lambda ()
                        (set! rw-hdl (%mimo-gdn-bank-install-rewriter! tenc bk (make-atomic-box #xFF) #xFF))
                        (for-each (lambda (b) (let ((bw (fxmax 1 (:- b :fixnum))))
                                                (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 256 #t 0)
                                                (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 256 #f 0)
                                                (set! compiled (fx+ compiled 2))))
                                  dyadic-widths)
                        (%mimo-gdn-bank-restore-rewriter! tenc rw-hdl)
                        (set! rw-hdl #f)))))))
            (lambda ()
              (when rw-hdl (%mimo-gdn-bank-restore-rewriter! tenc rw-hdl))
              (set! (gpu-program-wave-save-recur-in? prog) old-save)
              (set! (gpu-program-wave-gdn-readonly? prog) old-ro))))
        compiled))))

(def (%as-s32 toks) => :s32vector
  (cond
    ((s32vector? toks) (:- toks :s32vector))
    ((list? toks)
     (let* ((n (length toks)) (v (make-s32vector n 0)))
       (let lp ((xs toks) (i 0)) => :s32vector
         (if (null? xs) v
           (begin (s32vector-set! v i (:- (car xs) :fixnum)) (lp (cdr xs) (fx+ i 1)))))))
    ((vector? toks)
     (let* ((n (vector-length toks)) (v (make-s32vector n 0)))
       (do ((i 0 (fx+ i 1))) ((fx>= i n))
         (s32vector-set! v i (:- (vector-ref toks i) :fixnum)))
       v))
    (else (make-s32vector 0 0))))

(def (%as-max-gens-vec (N : :fixnum) (default-max : :fixnum) max-gens-opt) => :u32vector
  (let ((v (make-u32vector N (fxmax 1 default-max))))
    (cond
      ((vector? max-gens-opt)
       (do ((i 0 (fx+ i 1))) ((fx>= i (fxmin N (vector-length max-gens-opt))))
         (u32vector-set! v i (fxmax 1 (:- (vector-ref max-gens-opt i) :fixnum)))))
      ((pair? max-gens-opt)
       (let lp ((xs max-gens-opt) (i 0))
         (when (and (pair? xs) (fx< i N))
           (u32vector-set! v i (fxmax 1 (:- (car xs) :fixnum)))
           (lp (cdr xs) (fx+ i 1))))))
    v))

;; Execute an arbitrary queue of `N >= 1` heterogeneous conversations over ONE
;; shared immutable prefix `prefix-toks` (`P >= 0`) and `K` physical KV lanes
;; (`1 <= K <= 8` banked-GDN or `1 <= K <= 64` non-recurrent MoE/attention) via
;; continuous-batching `is_tree = 2` (`cb_mode`) slot recycling + trailing idle-lane
;; compaction (Lean Theorems 28 & 29, `0 B` extra weight DRAM, `0` stale-KV leak!).
(def (mimo-coalescer-run-continuous-queue!
       prog tenc prefix-toks request-prompts
       (max-gen : :fixnum := 64)
       max-lanes:             (max-lanes : :fixnum := 0)
       max-gens:              (max-gens #f)
       eos-ids:               (eos-ids '())
       sched-opt:             (sched-opt #f)
       gov-opt:               (gov-opt #f)
       b1-bytes:              (b1-bytes : :flonum := 4200000000.0)
       reuse-live-prefix-pos: (reuse-live-prefix-pos #f)
       pending-dirty?:        (pending-dirty? : :boolean := #f)
       strict-live-reuse?:    (strict-live-reuse? : :boolean := #f)
       on-prefix-plan:        (on-prefix-plan #f)
       on-wave-complete:      (on-wave-complete #f)
       on-lane-event:         (on-lane-event #f)
       gdn-pool-opt:          (gdn-pool-opt #f)
       pre-seeded:            (pre-seeded #f))
  => mimo-queue-report
  (let* ((has-rec?  (and (gpu-prog-has-recurrent? prog) #t))
         (pvec      (%as-s32 prefix-toks))
         (pvec-len  (s32vector-length pvec))
         (live-req? (fixnum? reuse-live-prefix-pos))
         (live-pos  (if live-req? (:- reuse-live-prefix-pos :fixnum) 0))
         (gpu-pos0  (if live-req? (:- (gpu-prog-pos prog) :fixnum) 0))
         (live-pos-ok? (and live-req? (not pending-dirty?) (fx> live-pos 0) (fx= gpu-pos0 live-pos)))
         (_live-chk (when (and live-req? (not live-pos-ok?) (or strict-live-reuse? (fx= pvec-len 0)))
                      (error "mimo-coalescer-run-continuous-queue!: live root reuse rejected (stale pos or dirty pending)"
                             gpu-pos0 live-pos pending-dirty?)))
         (use-live? live-pos-ok?)
         (P         (if use-live? live-pos pvec-len))
         (rlist     (if (vector? request-prompts) (vector->list request-prompts) request-prompts))
         (rvecs     (list->vector (map %as-s32 rlist)))
         (N         (vector-length rvecs))
         (max-k     (if has-rec?
                      +mimo-coalescer-max-streams+
                      +mimo-coalescer-max-streams-non-recurrent+))
         (min-cap   (mimo-discover-min-kv-cap prog)))
    (when (fx<= N 0)
      (error "mimo-coalescer-run-continuous-queue!: empty request queue" N))
    (let* ((mgvec    (%as-max-gens-vec N max-gen max-gens))
           (max-need (let lp ((i 0) (m 0))
                       (if (fx>= i N) m
                         (let ((pl (s32vector-length (vector-ref rvecs i))))
                           (when (fx<= pl 0)
                             (error "mimo-coalescer-run-continuous-queue!: empty private prompt for request" i))
                           (lp (fx+ i 1) (fxmax m (fx+ pl (u32vector-ref mgvec i))))))))
           (tot-work (let lp ((i 0) (s 0))
                       (if (fx>= i N) s
                         (lp (fx+ i 1) (fx+ s (s32vector-length (vector-ref rvecs i)) (u32vector-ref mgvec i))))))
           (K        (if (fx> max-lanes 0)
                       max-lanes
                       (let ((fit-k (if (and (fx> min-cap P) (fx> max-need 0))
                                      (fxquotient (fx- min-cap P) max-need)
                                      0)))
                         (fxmin N (fxmin max-k fit-k))))))
      (when (or (fx<= K 0) (fx> K max-k) (fx> K N))
        (error "mimo-coalescer-run-continuous-queue!: physical lane count K out of bounds" K max-k N))
      (let* ((single-rec-lane? (and has-rec? (fx= K 1) (fx= N 1)))
             (pooled?          (and has-rec? (not single-rec-lane?) (banked-gdn-pool? gdn-pool-opt)))
             (gdn-bank         (cond
                                 ((or (not has-rec?) single-rec-lane?) #f)
                                 (pooled?
                                  (let-values (((bk _hit?)
                                                (banked-gdn-pool-acquire!
                                                  (:- gdn-pool-opt banked-gdn-pool)
                                                  prog K %mimo-gdn-bank-alloc %mimo-gdn-bank-free!)))
                                    bk))
                                 (else (%mimo-gdn-bank-alloc prog K))))
             (banked?  (or single-rec-lane? (and gdn-bank #t))))
        (unless (if use-live?
                  (mimo-live-root-reuse-admissible?
                    gpu-pos0 live-pos pending-dirty? has-rec? K max-need min-cap gdn-banked?: banked?)
                  (mimo-coalesce-plan-admissible? has-rec? K P max-need min-cap gdn-banked?: banked?))
          (unless pooled? (%mimo-gdn-bank-free! prog gdn-bank))
          (error "mimo-coalescer-run-continuous-queue!: plan violates MIMO KV/recurrence bounds"
                 has-rec? banked? use-live? K P max-need min-cap))
        (when (procedure? on-prefix-plan)
          (on-prefix-plan use-live? (if use-live? 0 P) P))
        (let ((prev-rw #f)
              (installed? #f))
          (unwind-protect
            (let* ((S      (fxquotient (fx- min-cap P) K))
                   (nops   (gpu-prog-op-count prog))
                   (mseq   (gpu-prog-max-seq prog))
                   (emmu   (make-emmu-kv-tree mseq))
                   (gov    (or gov-opt (create-entropy-tree-governor b1-bytes (gpu-program-has-moe? prog) #f)))
                   (toks   (make-s32vector K 0))
                   (outs   (make-s32vector K -1))
                   (meta4  (make-u32vector 4 0))
                   (depths (make-u32vector K 0))
                   (pidx   (make-u32vector K 0))
                   (gcnt   (make-u32vector K 0))
                   (job-id (make-u32vector K 0))
                   (done?  (make-vector K #f))
                   (hist   (make-vector K '()))
                   (outv   (make-vector N '()))
                   (mask-box (make-atomic-box #xFF))
                   (w-lim  (fx+ tot-work (fx* 2 N) 4))
                   (t0     (%now-ms)))
              ;; 1. Either reuse ALREADY-PREFILLED live GPU KV/GDN root `[0 .. P)` (`0` re-prefill,
              ;;    Lean Theorem 47), OR reset & prefill shared immutable prefix `[0 .. P)` ONCE!
              (if use-live?
                (gpu-prog-ensure-batch-capacity! prog K)
                (begin
                  (gpu-prog-reset! prog)
                  (let ((pf-chunk (fxmin 512 (fxmax 1 P))))
                    (gpu-prog-ensure-batch-capacity! prog (fxmax K pf-chunk))
                    (let pf-lp ((pos 0))
                      (when (fx< pos P)
                        (let* ((c   (fxmin pf-chunk (fx- P pos)))
                               (sub (if (and (fx= pos 0) (fx= c P))
                                      pvec
                                      (let ((v (make-s32vector c 0)))
                                        (do ((i 0 (fx+ i 1))) ((fx>= i c))
                                          (s32vector-set! v i (s32vector-ref pvec (fx+ pos i))))
                                        v))))
                          (let ((rc (gpu-prog-begin-wave! prog sub c 0 #f)))
                            (unless (fx= rc 0)
                              (error "mimo-coalescer-run-continuous-queue!: prefix begin-wave failed" rc pos c))
                            (let ((tk (graph-tape-submit-range! tenc 0 nops c pos 0 0)))
                              (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                              (gpu-prog-release-tickets! prog)
                              (gpu-prog-end-wave! prog c 0 1 #f meta4)))
                          (pf-lp (fx+ pos c))))))))
              (let ((gdn-seed #f))
                (when gdn-bank
                  (%mimo-gdn-bank-broadcast-prefix! prog gdn-bank K)
                  (when pooled?
                    (let ((pool (:- gdn-pool-opt banked-gdn-pool)))
                      (banked-gdn-pool-mark-blitted! pool prog K)
                      (unless (banked-gdn-pool-wave-zero-admissible? pool prog K)
                        (error "mimo-coalescer-run-continuous-queue!: pooled GDN wave-0 blit invariant failed" K))))
                  (unless pre-seeded
                    (set! gdn-seed (mimo-try-gdn-reverse-bulk-suffix-prefill! prog tenc gdn-bank rvecs K N P S min-cap)))
                  (set! prev-rw (%mimo-gdn-bank-install-rewriter! tenc gdn-bank mask-box))
                  (set! installed? #t))
                (do ((b 0 (fx+ b 1))) ((fx>= b K)) (u32vector-set! job-id b b))
                (let-values (((w0 dw0 tg0 dm0)
                              (let ((sv (or pre-seeded gdn-seed)))
                                (if sv
                                  (mimo-seed-bulk-prefill-lanes! sv K S mgvec eos-ids depths pidx gcnt hist toks done? outv on-lane-event)
                                  (begin (do ((b 0 (fx+ b 1))) ((fx>= b K)) (s32vector-set! toks b (s32vector-ref (vector-ref rvecs b) 0)))
                                         (values 0 0 0 0.0))))))
                  (let loop ((w w0) (dec-w dw0) (tot-gen tg0) (dec-ms dm0) (nan-c 0)
                             (next-job K) (recycled 0) (compacts 0) (act-sum (fx* w0 K)) (blit-ms 0.0))
                => mimo-queue-report
                ;; 2a. Recycle any finished lane `b` immediately from pending queue (`depths[b] := 0`)!
                (let-values (((nj r-cnt r-lanes)
                              (let rlp ((b 0) (nj next-job) (rc 0) (rl '()))
                                (if (or (fx>= b K) (fx>= nj N))
                                  (values nj rc (reverse rl))
                                  (if (vector-ref done? b)
                                    (begin
                                      (u32vector-set! job-id b nj)
                                      (u32vector-set! depths b 0)
                                      (u32vector-set! pidx b 0)
                                      (u32vector-set! gcnt b 0)
                                      (vector-set! done? b #f)
                                      (vector-set! hist b '())
                                      (s32vector-set! toks b (s32vector-ref (vector-ref rvecs nj) 0))
                                      (rlp (fx+ b 1) (fx+ nj 1) (fx+ rc 1) (cons b rl)))
                                    (rlp (fx+ b 1) nj rc rl))))))
                  (let* ((rb-ms   (if (and gdn-bank (pair? r-lanes))
                                    (%mimo-gdn-bank-reset-lanes! prog gdn-bank r-lanes)
                                    0.0))
                         (n-blit  (fl+ blit-ms rb-ms))
                         (n-rec   (fx+ recycled r-cnt))
                         ;; 2b. Compute active count & trailing-compacted batch width `eff-K` (`<= K`)!
                         (alive-n (let lp ((b 0) (c 0))
                                    (if (fx>= b K) c
                                      (lp (fx+ b 1) (if (vector-ref done? b) c (fx+ c 1))))))
                         (eff-K   (let lp ((b (fx- K 1)))
                                    (cond ((fx< b 0) 0)
                                          ((not (vector-ref done? b)) (fx+ b 1))
                                          (else (lp (fx- b 1)))))))
                    (if (or (fx= alive-n 0) (fx= eff-K 0) (fx>= w w-lim))
                      (let* ((tot-ms (flmax 0.001 (fl- (%now-ms) t0)))
                             (eff-ms (if (fl> dec-ms 0.0) dec-ms tot-ms))
                             (atps   (fl/ (fl* (exact->inexact tot-gen) 1000.0) eff-ms))
                             (ptps   (fl/ atps (exact->inexact K)))
                             (mean-a (if (fx> w 0) (fl/ (exact->inexact act-sum) (exact->inexact w)) 0.0))
                             (sat    (fl/ mean-a (exact->inexact K)))
                             (gs     (entropy-governor-stats gov)))
                        (do ((b 0 (fx+ b 1))) ((fx>= b K))
                          (unless (vector-ref done? b)
                            (let ((jid (u32vector-ref job-id b)))
                              (vector-set! outv jid (reverse (vector-ref hist b)))
                              (when (procedure? on-lane-event) (on-lane-event jid -1 #t)))))
                        (make-mimo-queue-report
                          N K P S min-cap w dec-w tot-gen n-rec compacts mean-a sat n-blit
                          tot-ms eff-ms atps ptps
                          (:- (cdr (assq 'bpat-gb gs)) :flonum)
                          (:- (cdr (assq 'bpat-reduction-x gs)) :flonum)
                          0 nan-c outv))
                      (begin
                        (when (mimo-dark-slot-scheduler? sched-opt)
                          (let ((s-eff (fxmin 8 alive-n)))
                            (mimo-scheduler-admit-wave! sched-opt 'dense-projection 1 0 0 (fxmax 0 (fx- s-eff 1)) 0 0 0)))
                        (let* ((amask   (let lp ((b 0) (m 0))
                                          (if (fx>= b eff-K) m
                                            (lp (fx+ b 1)
                                                (if (vector-ref done? b)
                                                  m
                                                  (bitwise-ior m (arithmetic-shift 1 b)))))))
                               (gdn-m   (mimo-normalize-gdn-mask amask eff-K))
                               (_mask   (when installed?
                                          (let ((prev-m (atomic-box-swap! mask-box gdn-m (memory-order acquire-release))))
                                            (when (and (not (fx= prev-m gdn-m)) (vector? prev-rw))
                                              (graph-tape-set-op-rewriter! tenc
                                                (%mimo-gdn-bank-make-rw-tag (vector-ref prev-rw 1) (vector-ref prev-rw 2) (vector-ref prev-rw 3) gdn-m)
                                                (vector-ref prev-rw 4))))))
                               (n-cmp   (if (fx< eff-K K) (fx+ compacts 1) compacts))
                               (min-rem (let lp ((b 0) (mr 1073741823))
                                          (if (fx>= b eff-K) mr
                                            (lp (fx+ b 1)
                                                (if (vector-ref done? b) mr
                                                  (fxmin mr (fx- (s32vector-length (vector-ref rvecs (u32vector-ref job-id b))) (u32vector-ref pidx b))))))))
                               (lm-flag (if (mcone-wave-requires-lmhead? alive-n min-rem) 1 0))
                               (wt0     (%now-ms))
                               (plan-u8 (stage-continuous-batch-plan! emmu eff-K P S min-cap depths active-mask: amask))
                               (rc0     (gpu-prog-begin-wave! prog toks eff-K 0 plan-u8))
                               (tk      (if (fx= rc0 0) (graph-tape-submit-range! tenc 0 nops eff-K P lm-flag 0) -1))
                               (_wt     (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk)))
                               (_rel    (gpu-prog-release-tickets! prog))
                               ;; `advance-pos = 0`: shared prefix `P` stays immutable; `depths[b]` tracks lanes!
                               (rc2     (if (fx>= tk 0) (gpu-prog-end-wave! prog eff-K lm-flag 0 outs meta4) -1))
                               (wms     (flmax 0.01 (fl- (%now-ms) wt0)))
                               (nf      (if (fx= rc2 0) (u32vector-ref meta4 0) 1)))
                          (if (or (not (fx= rc2 0)) (fx> nf 0))
                            (loop w-lim dec-w tot-gen dec-ms (fx+ nan-c (fxmax 1 nf))
                                  nj n-rec n-cmp act-sum n-blit)
                            (let ((w-gen 0))
                              (do ((b 0 (fx+ b 1))) ((fx>= b eff-K))
                                (unless (vector-ref done? b)
                                  (let* ((jid  (u32vector-ref job-id b))
                                         (sv   (vector-ref rvecs jid))
                                         (slen (s32vector-length sv))
                                         (mg-b (u32vector-ref mgvec jid))
                                         (pi   (u32vector-ref pidx b))
                                         (dp   (u32vector-ref depths b))
                                         (ndp  (fxmin (fx- S 1) (fx+ dp 1))))
                                    (if (fx< (fx+ pi 1) slen)
                                      ;; Still prefilling request `jid`'s private prompt in lane `b`
                                      (begin
                                        (u32vector-set! pidx b (fx+ pi 1))
                                        (u32vector-set! depths b ndp)
                                        (s32vector-set! toks b (s32vector-ref sv (fx+ pi 1))))
                                      ;; Emitting live decode token for request `jid` (`0-ULP`!)
                                      (let ((nt (s32vector-ref outs b)))
                                        (u32vector-set! pidx b slen)
                                        (if (and (pair? eos-ids) (memv nt eos-ids))
                                          (begin
                                            (vector-set! outv jid (reverse (vector-ref hist b)))
                                            (vector-set! done? b #t)
                                            (when (procedure? on-lane-event) (on-lane-event jid -1 #t)))
                                          (let ((ng (fx+ (u32vector-ref gcnt b) 1)))
                                            (vector-set! hist b (cons nt (vector-ref hist b)))
                                            (u32vector-set! gcnt b ng)
                                            (set! w-gen (fx+ w-gen 1))
                                            (when (procedure? on-lane-event) (on-lane-event jid nt #f))
                                            (if (or (fx>= ng mg-b) (fx>= (fx+ dp 1) S))
                                              (begin
                                                (vector-set! outv jid (reverse (vector-ref hist b)))
                                                (vector-set! done? b #t)
                                                (when (procedure? on-lane-event) (on-lane-event jid -1 #t)))
                                              (begin
                                                (u32vector-set! depths b ndp)
                                                (s32vector-set! toks b nt))))))))))
                              ;; Observe honest `BPAT` (including any single-lane GDN recycle blit time!)
                              (when (fx> w-gen 0)
                                (entropy-governor-observe-wave!
                                  gov eff-K w-gen (fl+ wms rb-ms) 0.0
                                  (if (gpu-program-has-moe? prog) -1.0 (entropy-tree-governor-b1-bytes gov))
                                  0.0))
                              (when (procedure? on-wave-complete)
                                (on-wave-complete w eff-K w-gen))
                              (loop (fx+ w 1)
                                    (if (fx> w-gen 0) (fx+ dec-w 1) dec-w)
                                    (fx+ tot-gen w-gen)
                                    (if (fx> w-gen 0) (fl+ dec-ms wms rb-ms) dec-ms)
                                    nan-c nj n-rec n-cmp (fx+ act-sum alive-n) n-blit))))))))))))
            (when installed? (%mimo-gdn-bank-restore-rewriter! tenc prev-rw))
            (if pooled?
              (banked-gdn-pool-mark-dirty! (:- gdn-pool-opt banked-gdn-pool))
              (%mimo-gdn-bank-free! prog gdn-bank))))))))

;; Execute a single cohort of `K` distinct user prompts concurrently over ONE
;; shared prefix `prefix-toks` (`P >= 0`) via `mimo-coalescer-run-continuous-queue!`
;; (Single Source of Truth with automatic trailing idle-lane compaction!).
(def (mimo-coalescer-run-heterogeneous-sessions!
       prog tenc prefix-toks stream-prompts
       (max-gen : :fixnum := 64) eos-ids: (eos-ids '()) sched-opt: (sched-opt #f)
       gov-opt: (gov-opt #f) b1-bytes: (b1-bytes : :flonum := 4200000000.0)) => mimo-coalesced-report
  (let* ((K  (if (vector? stream-prompts) (vector-length stream-prompts) (length stream-prompts)))
         (qr (mimo-coalescer-run-continuous-queue! prog tenc prefix-toks stream-prompts max-gen
               max-lanes: K eos-ids: eos-ids sched-opt: sched-opt gov-opt: gov-opt b1-bytes: b1-bytes)))
    (using (r qr :- mimo-queue-report)
      (make-mimo-coalesced-report
        r.physical-lanes r.prefix-len r.lane-stride r.min-kv-cap
        r.waves-total r.decode-waves r.total-gen-tokens r.elapsed-ms r.decode-ms
        r.aggregate-tps r.per-stream-tps r.bpat-gb r.bpat-reduction-x
        r.extra-weight-bytes r.nan-count r.request-tokens))))

(.def (MimoWaveCoalescer. self [AlgorithmEngineBase.])
  feature-name:           'rfc-0005-heterogeneous-mimo-continuous-batch-coalescer
  implementation-name:    'zero-extra-dram-is-tree-2-continuous-queue-mimo-coalescer
  zero-ulp-exact?:        #t
  max-streams:            +mimo-coalescer-max-streams+
  max-streams-non-rec:    +mimo-coalescer-max-streams-non-recurrent+
  max-gdn-bank-bytes:     +mimo-gdn-max-bank-bytes+
  discover-min-kv-cap:    mimo-discover-min-kv-cap
  gdn-bank-bytes:         mimo-gdn-bank-bytes
  admissible?:               mimo-coalesce-plan-admissible?
  live-root-reuse-admissible?: mimo-live-root-reuse-admissible?
  release-gdn-pool!:           mimo-release-gdn-pool!
  prewarm-tapes!:              mimo-coalescer-prewarm-tapes!
  run-queue!:                  mimo-coalescer-run-continuous-queue!
  run-sessions!:          mimo-coalescer-run-heterogeneous-sessions!)
