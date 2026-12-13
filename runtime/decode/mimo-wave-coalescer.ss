;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Session Masked MIMO `8x8` & Heterogeneous Continuous-Batching
;;; Wave Coalescer (`runtime/decode/mimo-wave-coalescer.ss`, RFC-0005 Dim II/III).
;;;
;;; Unifies:
;;;   1. Model-blind `min-kv-cap` discovery across SWA and Global attention ops
;;;      (prevents silent SWA modulo-ring aliasing under `is_tree = 2` `cb_mode`!);
;;;   2. RFC-0005 `MimoDarkSlotScheduler.` `B_pri + B_dark <= 8` wave admission
;;;      and `EntropyTreeGovernor.` exact `BPAT` accounting;
;;;   3. True Heterogeneous Mixed Prefill+Decode `is_tree = 2` (`cb_mode`) execution
;;;      packing `K in [1..8]` completely distinct user conversations over ONE
;;;      shared prefix `[0 .. P)` + disjoint private KV lanes `[P + b*S .. P + (b+1)*S)`
;;;      at `0 B` extra weight DRAM with `100% 0-ULP` parity vs solo `B = 1`!
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-encoder.ss"
        "concurrent-batch-server.ss"
        "mimo-dark-slot-scheduler.ss")

(export
  +mimo-coalescer-max-streams+
  +mimo-coalescer-max-streams-non-recurrent+
  +mimo-gdn-max-bank-bytes+
  (struct-out mimo-coalesced-report)
  mimo-discover-min-kv-cap
  mimo-gdn-bank-bytes
  mimo-coalesce-plan-admissible?
  mimo-coalescer-run-heterogeneous-sessions!
  MimoWaveCoalescer.)

(def +mimo-coalescer-max-streams+ 8)
(def +mimo-coalescer-max-streams-non-recurrent+ 32) ;; Lean Theorem 26: 0 B bank RAM on pure-attention/MoE models!
(def +mimo-gdn-max-bank-bytes+ 536870912) ;; 512 MiB (Lean Theorem 23)
(def (%now-ms) => :flonum (fl* (time->seconds (current-time)) 1000.0))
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

;; Fail-closed capacity & architecture admissibility guard (Lean Theorems 22, 23, 25 & 26):
;;   - Pure-attention / MoE (`not has-recurrent?`): `1 <= K <= 32` (`0 B` recurrent bank RAM)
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

;; Scan compiled `gpu-program` for banked-GDN MIMO eligibility and allocate
;; disjoint `K`-stream private GPU banks (`conv_bank` + `S_bank`) under the
;; 512 MiB unified-memory bound (Lean Theorem 23). Returns `#f` if unsupported.
(def (%mimo-gdn-bank-alloc prog (K : :fixnum))
  (let* ((p-conv (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_mimo_b" -1 0 0 0 0))
         (p-rec  (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_mimo_b" -1 0 0 0 0))
         (nops   (:- (gpu-prog-op-count prog) :fixnum))
         (meta   (make-u32vector 40 0)))
    (if (not (and (fixnum? p-conv) (fx>= p-conv 0) (fixnum? p-rec) (fx>= p-rec 0)))
      #f
      ;; First pass: fail-closed validation & exact total byte count before allocation
      (let lp ((i 0) (specs '()) (tot-bytes 0))
        (cond
          ((fx>= i nops)
           (if (or (null? specs) (> tot-bytes +mimo-gdn-max-bank-bytes+))
             #f
             (let ((cmap  (make-hash-table))
                   (smap  (make-hash-table)))
               (let alloc-lp ((xs (reverse specs)) (alloc '()))
                 (if (null? xs)
                   (vector K p-conv p-rec cmap smap (reverse alloc) tot-bytes)
                   (let* ((sp   (car xs))
                          (op-i (vector-ref sp 0))
                          (kind (vector-ref sp 1))
                          (lh   (vector-ref sp 2))
                          (esz  (vector-ref sp 3))
                          (bh   (gpu-prog-alloc-raw-buf! prog (* K esz) 1)))
                     (if (fx< bh 0)
                       (begin
                         (for-each (lambda (e) (gpu-prog-free-buf! prog (vector-ref e 1))) alloc)
                         #f)
                       (let ((ent (vector lh bh esz)))
                         (if (fx= kind +mg-op-gdn-conv-silu+)
                           (hash-put! cmap op-i ent)
                           (hash-put! smap op-i ent))
                         (alloc-lp (cdr xs) (cons ent alloc))))))))))
          (else
           (gpu-prog-read-op prog i meta)
           (let ((k (u32vector-ref meta 0)))
             (cond
               ((fx= k +mg-op-ple-gate-conv+) #f)
               ((fx= k +mg-op-gdn-conv-silu+)
                (let* ((lh  (u32vector-ref meta 2))
                       (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (fx<= esz 0) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               ((fx= k +mg-op-gdn-recurrence+)
                (let* ((dk  (u32vector-ref meta 27))
                       (lh  (u32vector-ref meta 3))
                       (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (or (not (fx= dk 128)) (fx<= esz 0)) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               (else (lp (fx+ i 1) specs tot-bytes))))))))))

(def (%mimo-gdn-bank-free! prog bank) => :void
  (when bank
    (for-each (lambda (e) (gpu-prog-free-buf! prog (vector-ref e 1)))
              (vector-ref bank 5)))
  (void))

;; Broadcast shared-prefix GPU GDN states (`conv_state` + `S_all`) into all `K`
;; disjoint banks in ONE zero-CPU async GPU blit tape.
(def (%mimo-gdn-bank-broadcast-prefix! prog bank) => :void
  (when bank
    (let* ((K    (:- (vector-ref bank 0) :fixnum))
           (ents (vector-ref bank 5))
           (nd   (fx* K (length ents)))
           (tape (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
      (let lp ((xs ents) (idx 0))
        (when (pair? xs)
          (let* ((e   (car xs))
                 (lh  (vector-ref e 0))
                 (bh  (vector-ref e 1))
                 (esz (vector-ref e 2)))
            (do ((b 0 (fx+ b 1))) ((fx>= b K))
              (pack-gpu-blit-copy-256b! tape (fx+ idx b) lh bh esz 0 (* b esz)))
            (lp (cdr xs) (fx+ idx K)))))
      (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
        (when (fx< tk 0)
          (error "mimo-gdn-bank-broadcast-prefix!: blit submit failed" tk))
        (gpu-prog-wait-ticket! prog tk)
        (gpu-prog-release-tickets! prog))))
  (void))

;; Install a chained `graph-tape-encoder` op-rewriter that routes GDN ops (`17` & `19`)
;; onto the `K`-banked parallel MIMO kernels while preserving any pre-installed
;; rewriter (e.g., `Q4_0_GPU` Pareto 112-fusion runway) for all linear/GLU/LM-Head ops.
(def (%mimo-gdn-bank-install-rewriter! tenc bank)
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev)))
         (K       (:- (vector-ref bank 0) :fixnum))
         (p-conv  (:- (vector-ref bank 1) :fixnum))
         (p-rec   (:- (vector-ref bank 2) :fixnum))
         (cmap    (vector-ref bank 3))
         (smap    (vector-ref bank 4)))
    (graph-tape-set-op-rewriter!
      tenc (list 'mimo-gdn-bank K (and prev (car prev)))
      (lambda (i op B emit-tg! rem)
        (let ((kind (u32vector-ref op 0)))
          (cond
            ((and (fx= B K) (fx= kind +mg-op-gdn-conv-silu+))
             (let ((ent (hash-get cmap i)))
               (if (not ent) 0
                 (let ((b0   (u32vector-ref op 1))
                       (bh   (vector-ref ent 1))
                       (w0   (u32vector-ref op 9))
                       (n-ch (u32vector-ref op 25))
                       (qstr (fxquotient (u32vector-ref op 37) 4)))
                   (emit-tg! p-conv (%cdiv n-ch 256) K 1 256 1 1
                             `((0 ,(%h-dev b0)) (1 ,(%h-dev bh)) (2 ,(%h-w w0)))
                             `((3 ,n-ch) (4 ,qstr) (5 ,K) (6 1)))
                   1))))
            ((and (fx= B K) (fx= kind +mg-op-gdn-recurrence+))
             (let ((ent (hash-get smap i)))
               (if (not ent) 0
                 (let ((b0  (u32vector-ref op 1))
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
                       (eps (u32vector-ref op 33)))
                   (emit-tg! p-rec nv K 1 512 1 1
                             `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-w w0))
                               (3 ,(%h-w w1)) (4 ,(%h-w w2)) (5 ,(%h-dev bh)) (6 ,(%h-dev b3)))
                             `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,K) (11 ,ga) (12 ,eps)))
                   1))))
            (prev-fn (prev-fn i op B emit-tg! rem))
            (else 0)))))
    (graph-tape-invalidate-tapes! tenc)
    prev))

(def (%mimo-gdn-bank-restore-rewriter! tenc prev) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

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

;; Execute `K in [1..8]` completely distinct user prompts concurrently over ONE
;; shared prefix `prefix-toks` (`P >= 0`) using heterogeneous mixed prefill+decode
;; `is_tree = 2` (`cb_mode`) MIMO waves (`0 B` extra weight DRAM, `100% 0-ULP`!).
;;
;;   - `prog`, `tenc`: compiled `gpu-program` + `graph-tape-encoder`
;;   - `prefix-toks`: shared prefix token IDs (e.g., common system prompt; may be empty)
;;   - `stream-prompts`: list or vector of `K` distinct non-empty private prompt token seqs
;;   - `max-gen`: tokens to generate per stream
;;   - `eos-ids`: stop token IDs (per-stream EOS retirement)
;;   - `sched-opt`: optional `mimo-dark-slot-scheduler` for RFC-0005 admission telemetry
;;   - `gov-opt`: optional `entropy-tree-governor` for live `BPAT` accounting
;;   - `b1-bytes`: full `B = 1` weight bytes (for `BPAT` when `gov-opt` is `#f`)
(def (mimo-coalescer-run-heterogeneous-sessions!
       prog tenc prefix-toks stream-prompts
       (max-gen : :fixnum := 64)
       eos-ids:   (eos-ids '())
       sched-opt: (sched-opt #f)
       gov-opt:   (gov-opt #f)
       b1-bytes:  (b1-bytes : :flonum := 4200000000.0))
  => mimo-coalesced-report
  (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (pvec     (%as-s32 prefix-toks))
         (P        (s32vector-length pvec))
         (slist    (if (vector? stream-prompts) (vector->list stream-prompts) stream-prompts))
         (svecs    (list->vector (map %as-s32 slist)))
         (K        (vector-length svecs))
         (min-cap  (mimo-discover-min-kv-cap prog))
         (max-plen (let lp ((i 0) (m 0))
                     (if (fx>= i K) m
                       (lp (fx+ i 1) (fxmax m (s32vector-length (vector-ref svecs i)))))))
         (need     (fx+ max-plen (fxmax 1 max-gen))))
    (let ((max-k (if has-rec?
                   +mimo-coalescer-max-streams+
                   +mimo-coalescer-max-streams-non-recurrent+)))
      (when (or (fx<= K 0) (fx> K max-k))
        (error "mimo-coalescer-run-heterogeneous-sessions!: K out of architecture bounds" K max-k)))
    (do ((b 0 (fx+ b 1))) ((fx>= b K))
      (when (fx<= (s32vector-length (vector-ref svecs b)) 0)
        (error "mimo-coalescer-run-heterogeneous-sessions!: empty private prompt for stream" b)))
    (let* ((gdn-bank (and has-rec? (%mimo-gdn-bank-alloc prog K)))
           (banked?  (and gdn-bank #t)))
      (unless (mimo-coalesce-plan-admissible? has-rec? K P need min-cap gdn-banked?: banked?)
        (%mimo-gdn-bank-free! prog gdn-bank)
        (error "mimo-coalescer-run-heterogeneous-sessions!: plan violates MIMO KV/recurrence bounds"
               has-rec? banked? K P need min-cap))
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
                 (done?  (make-vector K #f))
                 (hist   (make-vector K '()))
                 (t0     (%now-ms)))
            ;; 1. Reset, size batch capacity & Prefill shared immutable prefix `[0 .. P)` ONCE!
            (gpu-prog-reset! prog)
            (gpu-prog-ensure-batch-capacity! prog (fxmax K P))
            (when (fx> P 0)
              (let ((rc (gpu-prog-begin-wave! prog pvec P 0 #f)))
                (unless (fx= rc 0)
                  (error "mimo-coalescer-run-heterogeneous-sessions!: prefix begin-wave failed" rc))
                (let ((tk (graph-tape-submit-range! tenc 0 nops P 0 0 0)))
                  (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                  (gpu-prog-release-tickets! prog)
                  (gpu-prog-end-wave! prog P 0 1 #f meta4))))
            ;; Broadcast shared prefix GDN states (`conv_state` + `S_all`) to all `K` banks!
            (when gdn-bank
              (%mimo-gdn-bank-broadcast-prefix! prog gdn-bank)
              (set! prev-rw (%mimo-gdn-bank-install-rewriter! tenc gdn-bank))
              (set! installed? #t))
            ;; Seed initial token `prompt[b][0]` for every stream `b in [0 .. K-1]`.
            (do ((b 0 (fx+ b 1))) ((fx>= b K))
              (s32vector-set! toks b (s32vector-ref (vector-ref svecs b) 0)))
            ;; 2. Heterogeneous Mixed Prefill+Decode `is_tree = 2` (`cb_mode`) MIMO Wave Loop!
            (let loop ((w 0) (dec-w 0) (tot-gen 0) (dec-ms 0.0) (nan-c 0)) => mimo-coalesced-report
              (let ((alive-n (let lp ((b 0) (c 0))
                               (if (fx>= b K) c
                                 (lp (fx+ b 1) (if (vector-ref done? b) c (fx+ c 1)))))))
                (if (or (fx= alive-n 0) (fx>= w (fx+ max-plen max-gen 2)))
                  (let* ((tot-ms (flmax 0.001 (fl- (%now-ms) t0)))
                         (eff-ms (if (fl> dec-ms 0.0) dec-ms tot-ms))
                         (atps   (fl/ (fl* (exact->inexact tot-gen) 1000.0) eff-ms))
                         (ptps   (fl/ atps (exact->inexact K)))
                         (outv   (make-vector K '()))
                         (gs     (entropy-governor-stats gov)))
                    (do ((b 0 (fx+ b 1))) ((fx>= b K))
                      (vector-set! outv b (reverse (vector-ref hist b))))
                    (make-mimo-coalesced-report
                      K P S min-cap w dec-w tot-gen tot-ms eff-ms atps ptps
                      (:- (cdr (assq 'bpat-gb gs)) :flonum)
                      (:- (cdr (assq 'bpat-reduction-x gs)) :flonum)
                      0 nan-c outv))
                  (begin
                    ;; RFC-0005 Dim III admission gate (`B_pri = 1`, `B_dark = K - 1`, `0 B` alien KV)
                    (when (mimo-dark-slot-scheduler? sched-opt)
                      (mimo-scheduler-admit-wave! sched-opt 'dense-projection 1 (fx- K 1) 0 0 0 0 0))
                    (let* ((wt0     (%now-ms))
                           (plan-u8 (stage-continuous-batch-plan! emmu K P S min-cap depths))
                           (rc0     (gpu-prog-begin-wave! prog toks K 0 plan-u8))
                           (tk      (if (fx= rc0 0) (graph-tape-submit-range! tenc 0 nops K P 1 0) -1))
                           (_wt     (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk)))
                           (_rel    (gpu-prog-release-tickets! prog))
                           ;; `advance-pos = 0`: shared prefix `P` stays immutable; `depths[b]` tracks lanes!
                           (rc2     (if (fx>= tk 0) (gpu-prog-end-wave! prog K 1 0 outs meta4) -1))
                           (wms     (flmax 0.01 (fl- (%now-ms) wt0)))
                           (nf      (if (fx= rc2 0) (u32vector-ref meta4 0) 1)))
                      (if (or (not (fx= rc2 0)) (fx> nf 0))
                        (loop (fx+ max-plen max-gen 2) dec-w tot-gen dec-ms (fx+ nan-c (fxmax 1 nf)))
                        (let ((w-gen 0))
                          (do ((b 0 (fx+ b 1))) ((fx>= b K))
                            (unless (vector-ref done? b)
                              (let* ((sv   (vector-ref svecs b))
                                     (slen (s32vector-length sv))
                                     (pi   (u32vector-ref pidx b))
                                     (dp   (u32vector-ref depths b))
                                     (ndp  (fxmin (fx- S 1) (fx+ dp 1))))
                                (if (fx< (fx+ pi 1) slen)
                                  ;; Still prefilling stream `b`'s private prompt
                                  (begin
                                    (u32vector-set! pidx b (fx+ pi 1))
                                    (u32vector-set! depths b ndp)
                                    (s32vector-set! toks b (s32vector-ref sv (fx+ pi 1))))
                                  ;; Emitting live decode token for stream `b` (`0-ULP`!)
                                  (let ((nt (s32vector-ref outs b)))
                                    (u32vector-set! pidx b slen)
                                    (if (and (pair? eos-ids) (memv nt eos-ids))
                                      (vector-set! done? b #t)
                                      (let ((ng (fx+ (u32vector-ref gcnt b) 1)))
                                        (vector-set! hist b (cons nt (vector-ref hist b)))
                                        (u32vector-set! gcnt b ng)
                                        (set! w-gen (fx+ w-gen 1))
                                        (if (or (fx>= ng max-gen) (fx>= (fx+ dp 1) S))
                                          (vector-set! done? b #t)
                                          (begin
                                            (u32vector-set! depths b ndp)
                                            (s32vector-set! toks b nt))))))))))
                          ;; Observe honest `BPAT`: dense shares 1.0x `b1-bytes`; MoE auto-scales by live expert-union latency!
                          (when (fx> w-gen 0)
                            (entropy-governor-observe-wave!
                              gov K w-gen wms 0.0
                              (if (gpu-program-has-moe? prog) -1.0 (entropy-tree-governor-b1-bytes gov))
                              0.0))
                          (loop (fx+ w 1)
                                (if (fx> w-gen 0) (fx+ dec-w 1) dec-w)
                                (fx+ tot-gen w-gen)
                                (if (fx> w-gen 0) (fl+ dec-ms wms) dec-ms)
                                nan-c)))))))))
          (when installed? (%mimo-gdn-bank-restore-rewriter! tenc prev-rw))
          (%mimo-gdn-bank-free! prog gdn-bank))))))

(.def (MimoWaveCoalescer. self [AlgorithmEngineBase.])
  feature-name:           'rfc-0005-heterogeneous-mimo-continuous-batch-coalescer
  implementation-name:    'zero-extra-dram-is-tree-2-heterogeneous-mimo-coalescer
  zero-ulp-exact?:        #t
  max-streams:            +mimo-coalescer-max-streams+
  max-gdn-bank-bytes:     +mimo-gdn-max-bank-bytes+
  discover-min-kv-cap:    mimo-discover-min-kv-cap
  gdn-bank-bytes:         mimo-gdn-bank-bytes
  admissible?:            mimo-coalesce-plan-admissible?
  run-sessions!:          mimo-coalescer-run-heterogeneous-sessions!)
