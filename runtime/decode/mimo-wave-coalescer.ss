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
  (struct-out mimo-coalesced-report)
  mimo-discover-min-kv-cap
  mimo-coalesce-plan-admissible?
  mimo-coalescer-run-heterogeneous-sessions!
  MimoWaveCoalescer.)

(def +mimo-coalescer-max-streams+ 8)
(def (%now-ms) => :flonum (fl* (time->seconds (current-time)) 1000.0))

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

;; Fail-closed capacity & architecture admissibility guard (Lean Theorem 21):
;;   - Non-recurrent attention model (`not has-recurrent?`)
;;   - `1 <= K <= 8` (`B_pri + B_dark <= 8`)
;;   - `P >= 0`, `S >= max-lane-need >= 1`, and `P + K * S <= min-kv-cap`
(def (mimo-coalesce-plan-admissible? (has-recurrent? : :boolean)
                                     (K : :fixnum)
                                     (prefix-len : :fixnum)
                                     (max-lane-need : :fixnum)
                                     (min-kv-cap : :fixnum)) => :boolean
  (and (not has-recurrent?)
       (fx>= K 1) (fx<= K +mimo-coalescer-max-streams+)
       (fx>= prefix-len 0) (fx>= max-lane-need 1)
       (fx<= (fx+ prefix-len (fx* K max-lane-need)) min-kv-cap)))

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
    (when (or (fx<= K 0) (fx> K +mimo-coalescer-max-streams+))
      (error "mimo-coalescer-run-heterogeneous-sessions!: K must be in [1..8]" K))
    (do ((b 0 (fx+ b 1))) ((fx>= b K))
      (when (fx<= (s32vector-length (vector-ref svecs b)) 0)
        (error "mimo-coalescer-run-heterogeneous-sessions!: empty private prompt for stream" b)))
    (unless (mimo-coalesce-plan-admissible? has-rec? K P need min-cap)
      (error "mimo-coalescer-run-heterogeneous-sessions!: plan violates MIMO KV/recurrence bounds"
             has-rec? K P need min-cap))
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
      ;; 1. Reset & Prefill shared immutable prefix `[0 .. P)` ONCE!
      (gpu-prog-reset! prog)
      (when (fx> P 0)
        (let ((rc (gpu-prog-begin-wave! prog pvec P 0 #f)))
          (unless (fx= rc 0)
            (error "mimo-coalescer-run-heterogeneous-sessions!: prefix begin-wave failed" rc))
          (let ((tk (graph-tape-submit-range! tenc 0 nops P 0 0 0)))
            (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
            (gpu-prog-release-tickets! prog)
            (gpu-prog-end-wave! prog P 0 1 #f meta4))))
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
                          nan-c)))))))))))

(.def (MimoWaveCoalescer. self [AlgorithmEngineBase.])
  feature-name:           'rfc-0005-heterogeneous-mimo-continuous-batch-coalescer
  implementation-name:    'zero-extra-dram-is-tree-2-heterogeneous-mimo-coalescer
  zero-ulp-exact?:        #t
  max-streams:            +mimo-coalescer-max-streams+
  discover-min-kv-cap:    mimo-discover-min-kv-cap
  admissible?:            mimo-coalesce-plan-admissible?
  run-sessions!:          mimo-coalescer-run-heterogeneous-sessions!)
