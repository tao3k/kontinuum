;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-collapse
;;; Feature:   Worker-Side GPU Universal Structural Collapse Execution Bridge
;;;            (`NVPR-T20..T22`, `:gerbil-parser` `LrStructuralZeroDramEngine` x
;;;             `mg_lmhead_shortlist` x `M-Cone` Open-Span Wavefront in `H(Y/~)`).
;;;
;;; Single-Authority Fail-Closed Architecture (ZERO dual-engine fallbacks):
;;;   - Schema compilation lives in pure-CPU `slot-dfa-schema-compiler.ss`
;;;     (Coordinator-safe, 0 GPU imports).
;;;   - Dispatches exhaustively on LALR(1) state topology via `nvpr-dfa-state-collapse-action`:
;;;       * Stage A (`forced-literal`, `deg == 1`) -> LALR(1) chain at `0` GPU waves!
;;;       * Stage B (`null? token-kinds`, `2 <= |lits| <= 64`) -> Canonical Quotient
;;;         Multi-Hop `mg_lmhead_shortlist` (`m*16` rows, `0` full-vocab scans,
;;;         additive chain-rule risk `Σ R_h^LCB <= 105 mnats`, EOS strict-prefix closure!)
;;;       * Stage C (`(str)` or `(number)`) -> bounded lexeme decode snapping straight
;;;         back to Stage A/B as soon as the lexeme closes!
;;;   - Unhandled LALR states FAIL CLOSED (ZERO unconstrained decode fallback).

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-try-set-once!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
                 ecc-prob-bp->risk-lcb-mnats ecc-shortlist-stride-padded-len)
        (only-in :tao3k/kontinuum/std/algorithms/nodecode-value-refutation-policy
                 +nvpr-max-trie-hops+ +nvpr-max-shortlist-branch+
                 +nvpr-dfa-action-shortlist-collapse+ nvpr-dfa-state-collapse-action)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
                 grammar-turn-snapshot? grammar-turn-snapshot-grammar-digest
                 grammar-turn-snapshot-entry compiled-grammar-entry-state-expectations-vec
                 lr-state-expectation?
                 lr-state-expectation-literals lr-state-expectation-token-kinds
                 lr-state-expectation-forced-literal grammar-snapshot-state-expectation)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
                 open-span-tail-ctx
                 open-span-tail-ctx?
                 make-open-span-tail-ctx
                 OpenSpanRunnerIface?
                 OpenSpanRunnerIface-init-prompt!
                 OpenSpanRunnerIface-pre-delta!
                 OpenSpanRunnerIface-sync-mtp-delta!
                 OpenSpanRunnerIface-sync-kv!
                 OpenSpanRunnerIface-rewind-to!
                 OpenSpanRunnerIface-run-span!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
                 make-closure-bpe-codec-iface make-lr-structural-oracle-iface
                 lr-structural-oracle-state lr-structural-oracle-accepted?
                 lr-structural-oracle-fork lr-structural-oracle-advance-lexeme!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 ecc-structural-decode-cert-rank
                 ecc-fused-forced-prefix-batch-cap
                 structured-open-span-warm-continue?
                 spec-multi-field-admissible?
                 spec-multi-field-rewind-pos
                 open-span-retained-prefix-len
                 open-span-rewind-target-pos
                 grouped-shortlist-fused-batch-cap
                 grouped-shortlist-field-regime-cap
                 multi-field-grouped-wave-admissible?
                 recur-multi-field-replay-action
                 open-span-opening-quote-retained?
                 structural-phase-cert-rank
                 open-span-merged-tail-admissible?
                 open-span-merged-rewind-target-pos
                 open-span-contiguous-chain-encode?
                 adaptive-kv-prompt-prefix-key)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 current-fused-prefill-spine-row)
        (only-in :tao3k/kontinuum/std/lease/holedag-mcone-nodecode-closure
                 +nd2-open-mode-spec-kv-rewind+
                 nd2-dfa-open-span-mode nd2-dfa-open-span-strategy-name
                 nd2-kv-rewind-pos nd2-kv-rewind-in-bounds?)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 +default-lean-batch-cap+ gpu-prog-batch-cap
                 gpu-prog-op-count gpu-prog-pos gpu-prog-set-pos! gpu-prog-read-op
                 gpu-prog-oopp-compacted?
                 gpu-prog-ensure-batch-capacity!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-u32! gpu-prog-read-f32! gpu-prog-wait-ticket!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!
                 gpu-prog-recur-snapshot! gpu-prog-recur-restore!
                 gpu-prog-recur-restore-and-replay!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator make-metal-tape-encoder)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder graph-tape-encoder?
                 graph-tape-encoder-shortlist-buf-id
                 graph-tape-encoder-shortlist-len graph-tape-set-shortlist!
                 graph-tape-clear-shortlist!
                 graph-tape-encoder-cache-hits graph-tape-encoder-cache-misses
                 graph-tape-submit-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-cert-kind
                 pre-wired-expert-slab-driver-mass-floor-q16
                 pre-wired-expert-slab-driver-gg-batch-cap
                 pre-wired-expert-slab-driver-set-certificate!
                 pre-wired-expert-slab-driver-prewarm-inram-ind-cache!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 BoundedKlCert. ArgmaxInvariantCert. ZeroUlpExactCert.)
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-vocab-size model-session-encode-text
                 model-session-decode-tokens->string
                 model-session-prefill-delta! model-session-last-prompt-ids
                 model-session-eos-ids)
        "dfa-schema-compiler.ss")

(export
  (import: "dfa-schema-compiler.ss")
  dfa-fused-forced-shortlist-admissible?
  dfa-open-span-wave-session-admissible?
  ecc-structural-decode-cert-rank
  ecc-fused-forced-prefix-batch-cap
  structured-open-span-warm-continue?
  spec-multi-field-admissible?
  spec-multi-field-rewind-pos
  open-span-retained-prefix-len
  open-span-rewind-target-pos
  grouped-shortlist-fused-batch-cap
  grouped-shortlist-field-regime-cap
  multi-field-grouped-wave-admissible?
  open-span-opening-quote-retained?
  structural-phase-cert-rank
  open-span-merged-tail-admissible?
  open-span-merged-rewind-target-pos
  open-span-contiguous-chain-encode?
  slot-dfa-prewarm-shortlist-tapes!
  slot-dfa-run-stream!
  slot-dfa-collapse-stats
  reset-slot-dfa-collapse-stats!)

;; Pure Lean-bound Single-Pass Fused Forced-Prefix + Shortlist Admission (`EC-3`,
;; `dfaFusedForcedShortlistAdmissible` in `ShannonDflashTurnCoherenceSafeSpmAndFusedDfaLaw.lean`):
;; fuses `2 <= pend-len` forced literal tokens + tail-only shortlist scoring (`lmB = 1`)
;; into ONE GPU forward pass instead of separate prefill + B=1 shortlist passes.
(def (dfa-fused-forced-shortlist-admissible?
       (pend-len : :fixnum) (sl-cnt : :fixnum) (vocab : :fixnum)) => :boolean
  (and (fx>= pend-len 2)
       (fx>= sl-cnt 2)
       (fx<= (fx* sl-cnt 16) vocab)))

;; Pure Lean-bound Greedy Stage-C Open-Span Wave-Session Admission (`EC-3`,
;; `dfaOpenSpanWaveSessionAdmissible`): admits speculative `EpistemicWaveSession` (`DFlash`)
;; strictly on greedy (`temp-milli == 0`) open spans when a warm wave session is available.
(def (dfa-open-span-wave-session-admissible?
       (temp-milli : :fixnum) (has-ws? : :boolean) (has-df? : :boolean)) => :boolean
  (and (fx= temp-milli 0) has-ws? has-df?))

(def +mg-op-lm-head-argmax+ 20)

(def *dfa-zero-gpu-ff-bytes* (make-atomic-fxbox 0))
(def *dfa-shortlist-hops*    (make-atomic-fxbox 0))
(def *dfa-open-span-toks*    (make-atomic-fxbox 0))
(def *dfa-spec-open-rewinds* (make-atomic-fxbox 0))
(def *dfa-fano-escapes*      (make-atomic-fxbox 0))
(def *dfa-faults*            (make-atomic-fxbox 0))
(def +dfa-shortlist-buf-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +dfa-bpe-enc-cache+       (make-concurrent-table 8 eq? eq?-hash))
(def +dfa-bpe-enc-max-per-rt+  512)
(def +dfa-schema-field-prior+  (make-atomic-box (make-concurrent-table 64 equal? equal?-hash)))
(def +dfa-prior-max-entries+   256)
(def (%dfa-prior-tbl) (atomic-box-ref +dfa-schema-field-prior+))

(def (%dfa-record-field-prior! (prior-pfx : :string) (sid : :fixnum) (lit : :string)) => :void
  (when (and (fx> (string-length prior-pfx) 0) (fx> (string-length lit) 0))
    (let ((tbl (%dfa-prior-tbl))
          (key (string-append prior-pfx ":" (number->string sid))))
      (when (fx>= (concurrent-table-size tbl) +dfa-prior-max-entries+)
        (set! tbl (make-concurrent-table 64 equal? equal?-hash))
        (atomic-box-set! +dfa-schema-field-prior+ tbl))
      (concurrent-table-set! tbl key lit)))
  (void))

(def (%dfa-lookup-field-prior (prior-pfx : :string) (sid : :fixnum) (lits : :list))
  (if (fx<= (string-length prior-pfx) 0)
    #f
    (let ((hit (concurrent-table-ref (%dfa-prior-tbl) (string-append prior-pfx ":" (number->string sid)) #f)))
      (and (string? hit) (member hit lits) hit))))

;; `SG-8a` + Stage B: Dynamic fused forced-prefix + shortlist batch ceiling derived strictly
;; from live backend capability and field amortization regime:
;;   - `F <= 2` -> `<= 16` (`coal-ind` / `Split-Ind`)
;;   - `F >= 3` on In-RAM -> `grouped-gemm-1cb` (`<= 64`)
;;   - `F >= 3` on Over-RAM `BoundedKl` (`nw = 1` compact + AMX Grouped-GEMM) -> `<= 64`.
(def (%dfa-fused-cap prog (field-cnt : :fixnum := 3)) => :fixnum
  (let* ((pdrv  (pre-wired-expert-slab-driver-for-prog prog))
         (ir?   (and (pre-wired-expert-slab-driver? pdrv)
                     (pre-wired-expert-slab-driver-inram-strided? pdrv)
                     #t))
         (ggcap (if (pre-wired-expert-slab-driver? pdrv)
                  (pre-wired-expert-slab-driver-gg-batch-cap pdrv)
                  0))
         (lcap  (fxmin (gpu-prog-batch-cap prog) +default-lean-batch-cap+))
         (bkl?  (and (pre-wired-expert-slab-driver? pdrv)
                     (not ir?)
                     (fx< (pre-wired-expert-slab-driver-mass-floor-q16 pdrv) 65536))))
    (cond
      ((and bkl? (fx>= field-cnt 2)) (fxmin lcap 64))
      (bkl?                          (fxmin lcap 32))
      (else (grouped-shortlist-field-regime-cap ir? field-cnt 3 ggcap lcap 16)))))

;; Stage B `B2`: Exact 0-ULP GDN recurrent state conservation helper for multi-field rewinds.
(def (%recur-rewind-gdn! prog (is-rec? : :boolean) (pos0 : :fixnum) (B : :fixnum) (r-tgt : :fixnum)) => :void
  (case (recur-multi-field-replay-action is-rec? pos0 B r-tgt)
    ((restore-only)
     (gpu-prog-recur-restore! prog)
     (void))
    ((restore-and-replay)
     (gpu-prog-recur-restore-and-replay! prog (fx- r-tgt pos0))
     (void))
    (else (void))))

(def (%snap-has-open-kinds? snap) => :boolean
  (let* ((ent (grammar-turn-snapshot-entry snap))
         (vec (compiled-grammar-entry-state-expectations-vec ent))
         (n   (vector-length vec)))
    (let lp ((i 0)) => :boolean
      (if (fx>= i n)
        #f
        (let ((exp (vector-ref vec i)))
          (if (and (lr-state-expectation? exp)
                   (pair? (lr-state-expectation-token-kinds exp)))
            #t
            (lp (fx+ i 1))))))))

;; `SG-8e`: CPU-only zero-cold-spike prewarm of `dfa-collapse`'s `v-sh = 64` shortlist
;; 1-CB tapes (`lm-off = B - 1` & `lm-off = 0`) during `SilenceWarm` (`0` GPU submits!).
(def (slot-dfa-prewarm-shortlist-tapes! prog tenc (vocab : :fixnum)) => :fixnum
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (if (or (not (graph-tape-encoder? tenc))
            (not (pre-wired-expert-slab-driver? pdrv))
            (not (pre-wired-expert-slab-driver-inram-strided? pdrv))
            (fx< vocab 64))
      0
      (let* ((sl-cap (fxmin vocab (fx* +nvpr-max-shortlist-branch+ 16)))
             (sl-buf (%dfa-ensure-shortlist-buf! prog sl-cap)))
        (if (fx< sl-buf 0)
          0
          (let ((tot 0))
            (dynamic-wind
              (lambda () (graph-tape-set-shortlist! tenc sl-buf 64))
              (lambda ()
                ;; Lean `SG-8e`: prewarm `lm-off = B - 1` fused forced-prefix shortlist tapes (`B = 4, 8, 16`)
                (for-each
                  (lambda (bw)
                    (parameterize ((current-fused-prefill-spine-row (fx- bw 1)))
                      (set! tot (fx+ tot (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                           pdrv tenc (list bw) '(64))))))
                  '(4 8 16)))
              (lambda () (graph-tape-clear-shortlist! tenc)))
            tot))))))

;; Lock-free POO/concurrent memoization of BPE literal encodings per runtime `rt`
;; (`SG-1`: eliminates repeated per-request `model-session-encode-text` on forced keys & enums).
(def (%dfa-encode-text-cached rt (txt : :string)) => :list
  (let* ((sub (or (concurrent-table-ref +dfa-bpe-enc-cache+ rt #f)
                  (let ((nt (make-concurrent-table 64 equal? equal?-hash)))
                    (concurrent-table-set! +dfa-bpe-enc-cache+ rt nt)
                    nt)))
         (hit (concurrent-table-ref sub txt #f)))
    (if (list? hit)
      hit
      (let ((toks (model-session-encode-text rt txt)))
        (when (and (list? toks) (fx< (concurrent-table-size sub) +dfa-bpe-enc-max-per-rt+))
          (concurrent-table-set! sub txt toks))
        (if (list? toks) toks '())))))

(def (%dfa-ensure-shortlist-buf! prog (sl-cap : :fixnum)) => :fixnum
  (let ((cur (concurrent-table-ref +dfa-shortlist-buf-cache+ prog #f)))
    (if (and (pair? cur) (fx>= (car cur) 0) (fx>= (cdr cur) sl-cap))
      (car cur)
      (let ((bid (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 16 sl-cap) 4) 0)))
        (when (fx>= bid 0)
          (concurrent-table-set! +dfa-shortlist-buf-cache+ prog (cons bid sl-cap)))
        bid))))

(def (slot-dfa-collapse-stats)
  (list (cons 'zero-gpu-ff-bytes (atomic-fxbox-ref *dfa-zero-gpu-ff-bytes* (memory-order acquire)))
        (cons 'shortlist-hops    (atomic-fxbox-ref *dfa-shortlist-hops*    (memory-order acquire)))
        (cons 'open-span-toks    (atomic-fxbox-ref *dfa-open-span-toks*    (memory-order acquire)))
        (cons 'spec-open-rewinds (atomic-fxbox-ref *dfa-spec-open-rewinds* (memory-order acquire)))
        (cons 'fano-escapes      (atomic-fxbox-ref *dfa-fano-escapes*      (memory-order acquire)))
        (cons 'dfa-cache-hits    (slot-dfa-compiler-cache-hits))
        (cons 'faults            (fx+ (atomic-fxbox-ref *dfa-faults* (memory-order acquire))
                                      (slot-dfa-compiler-faults)))))

(def (reset-slot-dfa-collapse-stats!) => :void
  (atomic-fxbox-set! *dfa-zero-gpu-ff-bytes* 0 (memory-order release))
  (atomic-fxbox-set! *dfa-shortlist-hops*    0 (memory-order release))
  (atomic-fxbox-set! *dfa-open-span-toks*    0 (memory-order release))
  (atomic-fxbox-set! *dfa-spec-open-rewinds* 0 (memory-order release))
  (atomic-fxbox-set! *dfa-fano-escapes*      0 (memory-order release))
  (atomic-fxbox-set! *dfa-faults*            0 (memory-order release))
  (reset-slot-dfa-compiler-stats!)
  (void))

(def (%record-dfa-fault! _e) (atomic-fxbox-fetch-add! *dfa-faults* 1 (memory-order relaxed)) (void))
(def (%now-ms) (* (host-clock-now-s) 1000.0))

(def (%done-vec (em : :fixnum) (wvs : :fixnum) (mwb : :fixnum) (mmb : :fixnum)
                (cum-r : :fixnum) (max-r : :fixnum) (esc? : :boolean) (t0 : :flonum))
  (let ((dt (inexact->exact (round (- (%now-ms) t0)))))
    (let ((ep (current-error-port)))
      (display (string-append "[dfa-timing] em=" (number->string (fxmax 1 em))
                              " wvs=" (number->string wvs)
                              " hops=" (number->string (atomic-fxbox-ref *dfa-shortlist-hops* (memory-order acquire)))
                              " open_toks=" (number->string (atomic-fxbox-ref *dfa-open-span-toks* (memory-order acquire)))
                              " tot=" (number->string dt) "ms\n") ep)
      (force-output ep))
    (vector (fxmax 1 em) wvs
            (if (fx= mwb 10000) 10000 mwb)
            (if (fx= mmb 10000) 10000 mmb)
            (if (and (not esc?) (fx<= cum-r max-r)) 100 0)
            dt #f #f)))

(def (%fail-vec (t0 : :flonum))
  (vector 0 0 0 0 0 (inexact->exact (round (- (%now-ms) t0))) #f #f))

;; ============================================================================
;; 1. Canonical Quotient `mg_lmhead_shortlist` Kernel (`NVPR-T7/T8/T22`)
;; ============================================================================

(def (%find-lmhead-blk-val-buf prog) => :fixnum
  (let ((nops (:- (gpu-prog-op-count prog) :fixnum)) (op (make-u32vector 40 0)))
    (let lp ((i (fx- nops 1))) => :fixnum
      (if (fx< i 0) -1
        (begin (gpu-prog-read-op prog i op)
               (if (fx= (u32vector-ref op 0) +mg-op-lm-head-argmax+)
                 (:- (u32vector-ref op 3) :fixnum)
                 (lp (fx- i 1))))))))

(def (%take-n (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (i 0) (acc '())) => :list
    (if (or (fx>= i k) (null? cur)) (reverse acc) (lp (cdr cur) (fx+ i 1) (cons (car cur) acc)))))

(def (%drop-n (xs : :list) (k : :fixnum)) => :list
  (:- (let lp ((cur xs) (i 0)) (if (or (fx>= i k) (null? cur)) cur (lp (cdr cur) (fx+ i 1)))) :list))

(def (%list-common-prefix (a : :list) (b : :list)) => :list
  (let lp ((xs a) (ys b) (acc '())) => :list
    (if (and (pair? xs) (pair? ys) (fx= (car xs) (car ys)))
      (lp (cdr xs) (cdr ys) (cons (car xs) acc))
      (reverse acc))))

(def (%lists-common-prefix (xss : :list)) => :list
  (if (null? xss) '()
    (:- (let lp ((cur (cdr xss)) (pfx (car xss)))
          (if (or (null? cur) (null? pfx)) pfx (lp (cdr cur) (%list-common-prefix pfx (car cur)))))
        :list)))

(def (%dedup-fixnums (xs : :list)) => :list
  (let lp ((cur xs) (seen '()) (acc '())) => :list
    (cond ((null? cur) (reverse acc))
          ((memv (car cur) seen) (lp (cdr cur) seen acc))
          (else (lp (cdr cur) (cons (car cur) seen) (cons (car cur) acc))))))

(def (%logits->winner-bp (logits : :f32vector) (n : :fixnum))
  (let* ((max-l (let lp ((i 0) (m -1.0e30)) (if (fx>= i n) m (lp (fx+ i 1) (max m (f32vector-ref logits i))))))
         (exps  (make-f64vector n 0.0))
         (sum-e (let lp ((i 0) (s 0.0))
                  (if (fx>= i n) s
                    (let ((ev (exp (- (f32vector-ref logits i) max-l))))
                      (f64vector-set! exps i ev) (lp (fx+ i 1) (+ s ev))))))
         (inv   (if (> sum-e 0.0) (/ 10000.0 sum-e) 0.0)))
    (let lp ((i 0) (wi 0) (wb -1) (rb -1))
      (if (fx>= i n)
        (values wi (fxmax 0 (fxmin 10000 wb)) (fxmax 0 (fxmin 10000 rb)))
        (let ((bp (inexact->exact (round (* (f64vector-ref exps i) inv)))))
          (cond ((fx> bp wb) (lp (fx+ i 1) i bp wb))
                ((fx> bp rb) (lp (fx+ i 1) wi wb bp))
                (else        (lp (fx+ i 1) wi wb rb))))))))

;; `SG-9a` Phase-Scoped Dual-Certificate Guard:
;; Stage B non-root shortlist waves (`lm-off = B-1`, `row_j > 0`) and forced-prefix delta
;; prefills (`tap_mh_f16` grounding) execute strictly under `ZeroUlpExactCert.` on In-RAM
;; strided backends via `dynamic-wind`, automatically restoring the turn's decode certificate
;; (`BoundedKlCert.` -> `Row 0` 0-ULP exact, 16K `FR-Spec` LM-Head, `lane 0` `tau`) for Stage C!
(def (%pdrv-cert-rank (pdrv : pre-wired-expert-slab-driver)) => :fixnum
  (case (pre-wired-expert-slab-driver-cert-kind pdrv)
    ((bounded-kl) 0)
    ((argmax-invariant) 1)
    (else 2)))

(def (%cert-for-rank (rk : :fixnum))
  (cond ((fx>= rk 2) ZeroUlpExactCert.)
        ((fx= rk 1)  ArgmaxInvariantCert.)
        (else        BoundedKlCert.)))

(def (%with-phase-cert prog (stage : :symbol) (thunk : :procedure))
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if (not (pre-wired-expert-slab-driver? pdrv))
      (thunk)
      (let* ((saved-rk (%pdrv-cert-rank pdrv))
             (inram?   (and (pre-wired-expert-slab-driver-inram-strided? pdrv) #t))
             (want-rk  (structural-phase-cert-rank stage saved-rk inram?)))
        (if (fx= want-rk saved-rk)
          (thunk)
          (dynamic-wind
            (lambda () (pre-wired-expert-slab-driver-set-certificate! pdrv (%cert-for-rank want-rk)))
            thunk
            (lambda () (pre-wired-expert-slab-driver-set-certificate! pdrv (%cert-for-rank saved-rk)))))))))

(def (%str-starts-with-at? (hay : :string) (off : :fixnum) (pfx : :string)) => :boolean
  (let ((hn (string-length hay))
        (pn (string-length pfx)))
    (if (or (fx< off 0) (fx> (fx+ off pn) hn))
      #f
      (let lp ((i 0))
        (or (fx>= i pn)
            (and (char=? (string-ref hay (fx+ off i)) (string-ref pfx i))
                 (lp (fx+ i 1))))))))

;; Hygienic `defrules` macro unifying pre-delta MTP sync, phase-cert delta/shortlist
;; execution, post-delta MTP chunk sync, and DFlash KV sync (`0` duplicated boilerplate!).
(defrules with-open-span-delta-sync ()
  ((_ prog runner has-open? toks-expr body ...)
   (let ((r      runner)
         (toks   toks-expr)
         (pos0   (:- (gpu-prog-pos prog) :fixnum))
         (sync?  (and has-open? (OpenSpanRunnerIface? runner))))
     (when (and sync? (pair? toks))
       (OpenSpanRunnerIface-pre-delta! r (:- (car toks) :fixnum)))
     (let ((res (begin body ...)))
       (when (and sync? (pair? toks))
         (OpenSpanRunnerIface-sync-mtp-delta! r pos0 toks)
         (OpenSpanRunnerIface-sync-kv! r))
       res))))

(def (%dfa-sync-open-kv! open-span-runner-opt (has-open? : :boolean)) => :void
  (when (and has-open? (OpenSpanRunnerIface? open-span-runner-opt))
    (OpenSpanRunnerIface-sync-kv! open-span-runner-opt))
  (void))

(def (%dfa-rewind-open-kv! prog open-span-runner-opt (rtgt : :fixnum)) => :boolean
  (if (OpenSpanRunnerIface? open-span-runner-opt)
    (and (OpenSpanRunnerIface-rewind-to! open-span-runner-opt rtgt) #t)
    (begin (gpu-prog-set-pos! prog rtgt) #t)))

(def (%flush-pending-to-cur-tok! rt prog (pending : :list) (fallback-tok : :fixnum)
                                 (open-span-runner-opt #f) (has-open? : :boolean := #f)) => :fixnum
  (let ((plen (length pending)))
    (cond
      ((fx> plen 1)
       (with-open-span-delta-sync prog open-span-runner-opt has-open? (%take-n pending (fx- plen 1))
         (%with-phase-cert prog 'stage-b-prefill-delta
           (lambda () (model-session-prefill-delta! rt (%take-n pending (fx- plen 1))))))
       (:- (list-ref pending (fx- plen 1)) :fixnum))
      ((fx= plen 1) (:- (car pending) :fixnum))
      (else fallback-tok))))

(def (%score-pending-shortlist! rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
                                (vocab : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum)
                                (fused-cap : :fixnum)
                                (pend-toks : :list) (fallback-tok : :fixnum) (tok-list : :list)
                                (open-span-runner-opt #f) (has-open? : :boolean := #f))
  (let* ((cnt   (length tok-list))
         (nb-p  (if (and (fx>= cnt 2) (fx<= cnt 4)) 4 cnt))
         (v-sh  (ecc-shortlist-stride-padded-len nb-p vocab)))
    (if (or (fx< b2 0) (fx<= nops 0) (fx<= v-sh 0) (fx< cnt 2) (fx< sl-buf 0) (fx> v-sh sl-cap))
      (values #f -1 0 0)
      (let* ((raw-p  (if (pair? pend-toks) pend-toks (list fallback-tok)))
             (raw-n  (length raw-p))
             ;; `SG-8a`: Single-pass fused forced-prefix + tail-only shortlist up to live
             ;; capability ceiling `fused-cap` (`<= 64` Grouped-GEMM on In-RAM, `<= 16` Over-RAM).
             (f-cap  (fxmin raw-n (fxmax 1 fused-cap)))
             (eff-p  (if (fx> raw-n f-cap)
                       (let* ((pre-n (fx- raw-n f-cap))
                              (pre-t (%take-n raw-p pre-n)))
                         (with-open-span-delta-sync prog open-span-runner-opt has-open? pre-t
                           (%with-phase-cert prog 'stage-b-prefill-delta
                             (lambda () (model-session-prefill-delta! rt pre-t))))
                         (%drop-n raw-p pre-n))
                       raw-p))
             (B      (length eff-p))
             (fused? (dfa-fused-forced-shortlist-admissible? B cnt vocab))
             (sl-u32 (make-u32vector v-sh 0))
             (tokB   (make-s32vector B 0))
             (outB   (make-s32vector B -1))
             (st4    (make-u32vector 4 0))
             (logits (make-f32vector cnt 0.0))
             (pad-id (:- (car tok-list) :fixnum)))
        (let fill-p ((i 0) (xs eff-p))
          (when (pair? xs)
            (s32vector-set! tokB i (:- (car xs) :fixnum))
            (fill-p (fx+ i 1) (cdr xs))))
        (let fill ((j 0) (xs tok-list))
          (when (fx< j nb-p)
            (let ((tid (if (pair? xs) (:- (car xs) :fixnum) pad-id)) (base (fx* j 16)))
              (do ((k 0 (fx+ k 1))) ((fx>= k 16)) (u32vector-set! sl-u32 (fx+ base k) tid)))
            (fill (fx+ j 1) (if (pair? xs) (cdr xs) '()))))
        (when fused? (gpu-prog-ensure-batch-capacity! prog B))
        (gpu-prog-write-u32! prog sl-buf 0 sl-u32 v-sh)
        (let ((old-b (graph-tape-encoder-shortlist-buf-id tenc))
              (old-l (graph-tape-encoder-shortlist-len tenc)))
          (dynamic-wind
            (lambda () (graph-tape-set-shortlist! tenc sl-buf v-sh))
            (lambda ()
              (%with-phase-cert prog 'stage-b-shortlist
                (lambda ()
                  (let* ((pos0 (:- (gpu-prog-pos prog) :fixnum))
                         (_pre (when (and has-open? (OpenSpanRunnerIface? open-span-runner-opt))
                                 (OpenSpanRunnerIface-pre-delta! open-span-runner-opt (:- (car eff-p) :fixnum))))
                         (r0   (gpu-prog-begin-wave! prog tokB B 0 #f))
                         (tk   (if (fx= r0 0)
                                 (if fused?
                                   (parameterize ((current-fused-prefill-spine-row (fx- B 1)))
                                     (graph-tape-submit-range! tenc 0 nops B pos0 1 0))
                                   (graph-tape-submit-range! tenc 0 nops 1 pos0 1 0))
                                 -1))
                         (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                         (r2   (if (fx= r1 0) (gpu-prog-end-wave! prog B 1 1 outB st4) -1)))
                    (if (not (fx= r2 0))
                      (values #f -1 0 0)
                      (begin
                        (when (and has-open? (OpenSpanRunnerIface? open-span-runner-opt))
                          (OpenSpanRunnerIface-sync-mtp-delta! open-span-runner-opt pos0 eff-p)
                          (OpenSpanRunnerIface-sync-kv! open-span-runner-opt))
                        (gpu-prog-read-f32! prog b2 0 logits cnt)
                        (let-values (((wi wb rb) (%logits->winner-bp logits cnt)))
                          (values #t (:- (list-ref tok-list wi) :fixnum) wb (fxmax 0 (fx- wb rb))))))))))
            (lambda () (graph-tape-set-shortlist! tenc old-b old-l))))))))

(def (%str-downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%str-contains-ci? (hay-lc : :string) (needle : :string)) => :boolean
  (let* ((nd (%str-downcase needle))
         (hn (string-length hay-lc))
         (nn (string-length nd)))
    (if (or (fx<= nn 0) (fx> nn hn))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let chk ((j 0))
             (or (fx>= j nn)
                 (and (char=? (string-ref hay-lc (fx+ i j)) (string-ref nd j))
                      (chk (fx+ j 1)))))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%strip-quotes (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx>= n 2) (char=? (string-ref s 0) #\") (char=? (string-ref s (fx- n 1)) #\"))
      (substring s 1 (fx- n 1))
      s)))

(def (%norm-sep-lc (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (let ((c (char-downcase (string-ref s i))))
        (string-set! out i (if (or (char=? c #\_) (char=? c #\-)) #\space c))))))

(def (%strip-seps-lc (s : :string)) => :string
  (let ((n (string-length s)) (out (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) (get-output-string out))
      (let ((c (char-downcase (string-ref s i))))
        (unless (or (char=? c #\_) (char=? c #\-) (char-whitespace? c))
          (write-char c out))))))

(def (%split-stems (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st -1) (acc '())) => :list
      (cond
        ((fx>= i n)
         (reverse (if (and (fx>= st 0) (fx>= (fx- n st) 4)) (cons (substring s st n) acc) acc)))
        ((let ((c (string-ref s i))) (or (char-alphabetic? c) (char-numeric? c)))
         (lp (fx+ i 1) (if (fx< st 0) i st) acc))
        (else
         (lp (fx+ i 1) -1 (if (and (fx>= st 0) (fx>= (fx- i st) 4)) (cons (substring s st i) acc) acc)))))))

;; Zero-GPU prompt-grounded & prefix-prior enum guesser (`SG-6a` + `SG-8b`):
;;   1. Normalized phrase containment (`_` / `-` -> space, e.g. `binary_search` <-> `binary search`).
;;   2. Unique informative stem match (`len >= 4`, e.g. `dflash` in `dflash_block_diffusion`,
;;      `inram` in `in-RAM`).
;;   3. Conditional `(schema-digest, prompt-prefix-key, sid)` prior (strictly speculative,
;;      NEVER hard-forced, ALWAYS overridden by prompt-grounding and verified `0-ULP` by GPU!).
(def (%pick-spec-guess-grounded (prompt-norm : :string) (prompt-compact : :string)
                                (prior-pfx : :string) (sid : :fixnum) (lits : :list))
  (or
    (and (fx> (string-length prompt-norm) 0)
         (let lp ((xs lits))
           (cond
             ((null? xs) #f)
             ((let* ((core (%strip-quotes (:- (car xs) :string)))
                     (cn   (%norm-sep-lc core)))
                (and (fx>= (string-length cn) 2) (%str-contains-ci? prompt-norm cn)))
              (:- (car xs) :string))
             (else (lp (cdr xs))))))
    (and (fx> (string-length prompt-compact) 0)
         (let ((hits
                 (let lp ((xs lits) (acc '()))
                   (if (null? xs)
                     acc
                     (let* ((core  (%strip-quotes (:- (car xs) :string)))
                            (stems (%split-stems (%str-downcase core)))
                            (m?    (let chk ((ss stems))
                                     (and (pair? ss)
                                          (or (%str-contains-ci? prompt-compact (car ss))
                                              (chk (cdr ss)))))))
                       (lp (cdr xs) (if m? (cons (:- (car xs) :string) acc) acc)))))))
           (and (pair? hits) (null? (cdr hits)) (car hits))))
    (%dfa-lookup-field-prior prior-pfx sid lits)))

;; `SG-6a` + `SG-8b`: Shortlist-Fused Multi-Field Speculative Verification in ONE `B <= fused-cap`
;; wave (`lm-off = 0` + `mg_lmhead_shortlist` `v-sh in {64, 240}` -> `0.06 ms` LM-head,
;; ZERO 262K full-vocab LM-head tax!). Reads exact per-row shortlist logits `b2[row * nb + k]`
;; for every packed decision row `r_j`, guaranteeing exact per-field shortlist argmax & risk
;; with ZERO cross-field interference and ZERO out-of-grammar fallbacks!
(def (%try-spec-multi-field-wave!
       rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
       (vocab : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum) (fused-cap : :fixnum)
       snap raw (prompt-norm : :string) (prompt-compact : :string) (prior-pfx : :string)
       (pend0 : :list) (first-in-tok : :fixnum)
       (lits0 : :list) (lw0? : :boolean) (emit-text-str! : :procedure)
       (open-span-runner-opt #f) (has-open? : :boolean := #f)
       (is-rec? : :boolean := #f))
  (let* ((base-p (if (pair? pend0) pend0 (list first-in-tok)))
         (b0     (length base-p)))
    (if (or (fx< b2 0) (fx< sl-buf 0) (fx<= nops 0) (fx>= b0 fused-cap))
      (values #f pend0 0 0 lw0? #f)
      ;; Build speculative chain up to `B <= fused-cap` on a forked LALR oracle (`O(1)`).
      (let-values (((_if fk) (lr-structural-oracle-fork raw)))
        (if (not fk)
          (values #f pend0 0 0 lw0? #f)
          (let pack-lp ((cur-toks base-p) (cur-lits lits0) (cur-lw? lw0?)
                        (cps-rev '()) (fields 0))
            (let* ((cur-sid  (lr-structural-oracle-state fk))
                   (cands    (map (lambda (s) (cons s (%dfa-encode-text-cached rt s))) cur-lits))
                   (pfx      (%lists-common-prefix (map cdr cands)))
                   (plen     (length pfx))
                   (cand-1st (map (lambda (c) (let ((r (%drop-n (cdr c) plen))) (cons (car c) r))) cands))
                   (all-nonempty? (let chk ((xs cand-1st))
                                    (or (null? xs) (and (pair? (cdr (car xs))) (chk (cdr xs))))))
                   (dec-toks (if (fx> plen 0) (append cur-toks pfx) cur-toks))
                   (dec-len  (length dec-toks))
                   (row-idx  (fx- dec-len 1)))
              (if (or (not all-nonempty?) (fx> dec-len fused-cap))
                (%exec-spec-multi-field-plan!
                  rt prog tenc b2 nops vocab sl-buf sl-cap fused-cap snap raw prior-pfx pend0 cur-toks (reverse cps-rev) fields lw0? emit-text-str! open-span-runner-opt has-open? is-rec?)
                (let* ((guess0     (%pick-spec-guess-grounded prompt-norm prompt-compact prior-pfx cur-sid cur-lits))
                       (guess      (or guess0 (:- (car cur-lits) :string)))
                       (grounded?  (and (string? guess0) #t))
                       (g-pair     (assoc guess cand-1st))
                       (g-rem      (if g-pair (cdr g-pair) '()))
                       (g-first    (if (pair? g-rem) (car g-rem) -1))
                       ;; Allow speculative lookahead on prompt/prior-grounded fields OR low-branching
                       ;; closed enums (`|cur-lits| <= 3`) so cold Turn-1 JSON packs into 1-2 waves!
                       (g-ok?      (and (or grounded? (fx<= (length cur-lits) 3))
                                        (pair? g-rem)
                                        (lr-structural-oracle-advance-lexeme! fk guess)))
                       (gn         (string-length guess))
                       (lw-g?      (and (fx> gn 0) (%ident-char? (string-ref guess (fx- gn 1)) #f)))
                       (chain0     (if g-ok? (%advance-lr-forced-chain! snap fk 64) ""))
                       (clen0      (string-length chain0))
                       (sep-c?     (and lw-g? (fx> clen0 0) (%ident-char? (string-ref chain0 0) #t)))
                       (chain-str  (if sep-c? (string-append " " chain0) chain0))
                       (clen       (string-length chain-str))
                       (lw-c?      (if (fx> clen 0) (%ident-char? (string-ref chain-str (fx- clen 1)) #f) lw-g?))
                       (chain-toks (if (fx> clen 0) (%dfa-encode-text-cached rt chain-str) '()))
                       ;; Check if the NEXT state is another Stage-B choice point!
                       (exp-nxt    (and g-ok? (not (lr-structural-oracle-accepted? fk))
                                        (grammar-snapshot-state-expectation snap (lr-structural-oracle-state fk))))
                       (kinds-nxt  (if (lr-state-expectation? exp-nxt) (lr-state-expectation-token-kinds exp-nxt) '()))
                       (raw-l-nxt  (if (lr-state-expectation? exp-nxt) (lr-state-expectation-literals exp-nxt) '()))
                       (lits-nxt   (if (and (null? kinds-nxt) (pair? raw-l-nxt) (pair? (cdr raw-l-nxt)))
                                     (%filter-stack-legal-lits fk raw-l-nxt)
                                     '()))
                       (all-w-nxt? (and lw-c? (pair? lits-nxt)
                                        (let chk ((xs lits-nxt))
                                          (or (null? xs)
                                              (let ((s (:- (car xs) :string)))
                                                (and (fx> (string-length s) 0)
                                                     (%ident-char? (string-ref s 0) #t)
                                                     (chk (cdr xs))))))))
                       (sp-toks    (if all-w-nxt? (%dfa-encode-text-cached rt " ") '()))
                       (after-toks (append g-rem chain-toks sp-toks))
                       (full-toks  (append dec-toks after-toks))
                       (full-len   (length full-toks))
                       (cp         (vector row-idx cand-1st pfx guess g-first g-rem chain-str chain-toks all-w-nxt? lw-c? (lr-structural-oracle-accepted? fk) 0 cur-sid)))
                  (cond
                    ;; Another Stage-B field fits in `B <= fused-cap` -> keep packing!
                    ((and g-ok? (pair? lits-nxt) (pair? (cdr lits-nxt)) (fx<= full-len (fx- fused-cap 1))
                          (fx< (length lits-nxt) +nvpr-max-shortlist-branch+))
                     (pack-lp full-toks lits-nxt (if all-w-nxt? #f lw-c?) (cons cp cps-rev) (fx+ fields 1)))
                    ;; Commit strictly `F >= 2` prompt-grounded/prior multi-field wave (ZERO `F = 1` tail bloat!)
                    (else
                     (let* ((final-toks dec-toks)
                            (final-cps  (reverse (cons (vector row-idx cand-1st pfx guess g-first g-rem chain-str chain-toks #f lw-c? (lr-structural-oracle-accepted? fk) 0 cur-sid)
                                                       cps-rev))))
                       (%exec-spec-multi-field-plan!
                         rt prog tenc b2 nops vocab sl-buf sl-cap fused-cap snap raw prior-pfx pend0 final-toks final-cps (fx+ fields 1) lw0? emit-text-str! open-span-runner-opt has-open? is-rec?)))))))))))))

(def (%index-of-fixnum (xs : :list) (v : :fixnum)) => :fixnum
  (let lp ((cur xs) (i 0 :- :fixnum)) => :fixnum
    (cond ((null? cur) -1)
          ((fx= (:- (car cur) :fixnum) v) i)
          (else (lp (cdr cur) (fx+ i 1))))))

(def (%exec-spec-multi-field-plan!
       rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
       (vocab : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum) (fused-cap : :fixnum)
       snap raw (prior-pfx : :string) (orig-pend : :list) (toks : :list) (cps : :list) (fields : :fixnum) (lw0? : :boolean)
       (emit-text-str! : :procedure) (open-span-runner-opt #f) (has-open? : :boolean := #f)
       (is-rec? : :boolean := #f))
  (let* ((B       (length toks))
         ;; Collect union of distinguishing first tokens across all packed checkpoints (`U <= 15`
         ;; so `v-sh = U_pad * 16 <= 240 < 256` -> guaranteed `mg_lmhead_shortlist` stride `16`,
         ;; `b2[row * U_pad + k]` = exact logit of token `k` at row `row` in `0.06 ms`!).
         (u-toks  (%dedup-fixnums
                    (let collect ((xs cps) (acc '()))
                      (if (null? xs) (reverse acc)
                        (let ((c1s (vector-ref (car xs) 1)))
                          (collect (cdr xs)
                                   (let inner ((ys c1s) (a acc))
                                     (if (null? ys) a
                                       (let ((rem (cdr (car ys))))
                                         (inner (cdr ys) (if (pair? rem) (cons (car rem) a) a)))))))))))
         (u-cnt   (length u-toks))
         ;; Bucket shortlist width into strictly `{4, 15}` -> `v-sh in {64, 240}` for ~100% tape cache hits!
         (nb-pad  (cond ((fx<= u-cnt 4) 4)
                        ((fx<= u-cnt 15) 15)
                        (else 0)))
         ;; With `P2-5` 1-CB AMX Grouped-GEMM (`fused-cap > 16`), allow `F >= 2` up to `fused-cap`
         ;; so 2-field tail batches (`B = 20..40`) collapse in ONE 1-CB wave instead of 2 fallbacks!
         (eff-cap (if (fx>= fields 2) fused-cap (fxmin fused-cap 16)))
         (v-sh    (fx* nb-pad 16)))
    (if (not (and (pair? cps)
                  (multi-field-grouped-wave-admissible?
                    is-rec? B fields eff-cap u-cnt 15 is-rec? (gpu-prog-oopp-compacted? prog))
                  (fx> nb-pad 0)
                  (fx<= v-sh sl-cap) (fx<= v-sh vocab)))
      (values #f orig-pend 0 0 lw0? #f)
      (let* ((sl-u32 (make-u32vector v-sh 0))
             (tokB   (make-s32vector B 0))
             (outB   (make-s32vector B -1))
             (st4    (make-u32vector 4 0))
             (b2-n   (fx* B nb-pad))
             (b2-f32 (make-f32vector b2-n 0.0))
             (pad-id (:- (car u-toks) :fixnum)))
        (let fill-p ((i 0) (xs toks))
          (when (pair? xs)
            (s32vector-set! tokB i (:- (car xs) :fixnum))
            (fill-p (fx+ i 1) (cdr xs))))
        (let fill-sl ((j 0) (xs u-toks))
          (when (fx< j nb-pad)
            (let ((tid  (if (pair? xs) (:- (car xs) :fixnum) pad-id))
                  (base (fx* j 16)))
              (do ((k 0 (fx+ k 1))) ((fx>= k 16))
                (u32vector-set! sl-u32 (fx+ base k) tid))
              (fill-sl (fx+ j 1) (if (pair? xs) (cdr xs) '())))))
        (gpu-prog-ensure-batch-capacity! prog B)
        (gpu-prog-write-u32! prog sl-buf 0 sl-u32 v-sh)
        (let ((old-b (graph-tape-encoder-shortlist-buf-id tenc))
              (old-l (graph-tape-encoder-shortlist-len tenc))
              (pos0  (:- (gpu-prog-pos prog) :fixnum)))
          (dynamic-wind
            (lambda () (graph-tape-set-shortlist! tenc sl-buf v-sh))
            (lambda ()
              (let* ((_snap (when is-rec? (gpu-prog-recur-snapshot! prog)))
                     (r2 (%with-phase-cert prog 'stage-b-shortlist
                           (lambda ()
                             (let* ((r0 (gpu-prog-begin-wave! prog tokB B (if is-rec? 1 0) #f))
                                    (tk (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops B pos0 1 0) -1))
                                    (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                               (if (fx= r1 0) (gpu-prog-end-wave! prog B 1 1 outB st4) -1))))))
                (if (not (fx= r2 0))
                  (begin
                    (when is-rec? (gpu-prog-recur-restore! prog))
                    (values #f orig-pend 0 0 lw0? #f))
                  (begin
                    (gpu-prog-read-f32! prog b2 0 b2-f32 b2-n)
                    (atomic-fxbox-fetch-add! *dfa-shortlist-hops* 1 (memory-order relaxed))
                    ;; Walk checkpoints and evaluate EXACT per-field shortlist argmax from `b2[row * nb-pad + k]`!
                    (let walk ((rem-cps cps) (em-acc 0) (lw-cur lw0?) (idx 0))
                      (if (null? rem-cps)
                        (begin
                          (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                          (values #t '() em-acc 1 lw-cur (lr-structural-oracle-accepted? raw)))
                        (let* ((cp        (car rem-cps))
                               (row-idx   (:- (vector-ref cp 0) :fixnum))
                               (cand-1st  (vector-ref cp 1))
                               (guess     (:- (vector-ref cp 3) :string))
                               (g-rem     (vector-ref cp 5))
                               (chain-str (:- (vector-ref cp 6) :string))
                               (chain-toks (vector-ref cp 7))
                               (sp-next?  (vector-ref cp 8))
                               (lw-c?     (vector-ref cp 9))
                               (cp-sid    (if (fx>= (vector-length cp) 13) (:- (vector-ref cp 12) :fixnum) -1))
                               (ftoks     (%dedup-fixnums (map (lambda (c) (car (cdr c))) cand-1st)))
                               (row-base  (fx* row-idx nb-pad))
                               ;; Find exact shortlist winner strictly among `cp`'s OWN legal `ftoks`!
                               (win-tid
                                 (let best ((xs ftoks) (bt -1) (bv -1.0e30))
                                   (if (null? xs) bt
                                     (let* ((ft (:- (car xs) :fixnum))
                                            (ui (%index-of-fixnum u-toks ft))
                                            (lv (if (fx>= ui 0) (f32vector-ref b2-f32 (fx+ row-base ui)) -1.0e30)))
                                       (if (> lv bv)
                                         (best (cdr xs) ft lv)
                                         (best (cdr xs) bt bv))))))
                               (matches   (let mf ((xs cand-1st) (acc '()))
                                            (if (null? xs) (reverse acc)
                                              (let ((c (car xs)))
                                                (mf (cdr xs)
                                                    (if (and (pair? (cdr c)) (fx= (car (cdr c)) win-tid))
                                                      (cons c acc)
                                                      acc)))))))
                          (cond
                            ;; Unique exact shortlist match with our speculative guess!
                            ((and (pair? matches) (null? (cdr matches))
                                  (string=? (car (car matches)) guess)
                                  (lr-structural-oracle-advance-lexeme! raw guess))
                             (when (fx>= cp-sid 0) (%dfa-record-field-prior! prior-pfx cp-sid guess))
                             (emit-text-str! guess)
                             (let* ((em1 (fx+ em-acc (fxmax 1 (fxquotient (fx+ (string-length guess) 3) 4))))
                                    (is-last? (null? (cdr rem-cps))))
                               (if (not is-last?)
                                 (begin
                                   (when (fx> (string-length chain-str) 0)
                                     (%advance-lr-forced-chain! snap raw 64)
                                     (emit-text-str! chain-str)
                                     (atomic-fxbox-fetch-add! *dfa-zero-gpu-ff-bytes* (string-length chain-str) (memory-order relaxed)))
                                   (when sp-next? (emit-text-str! " "))
                                   (walk (cdr rem-cps)
                                         (fx+ em1 (if (fx> (string-length chain-str) 0)
                                                    (fxmax 1 (fxquotient (fx+ (string-length chain-str) 3) 4))
                                                    0))
                                         (if sp-next? #f lw-c?)
                                         (fx+ idx 1)))
                                 ;; Last checkpoint in wave: all `take-after` tokens after `row-idx` are ALREADY in KV!
                                 (let* ((take-a    (if (fx>= (vector-length cp) 12) (:- (vector-ref cp 11) :fixnum) (length g-rem)))
                                        (after-all (append g-rem chain-toks))
                                        (rem-after (%drop-n after-all take-a)))
                                   (when (fx> (string-length chain-str) 0)
                                     (%advance-lr-forced-chain! snap raw 64)
                                     (emit-text-str! chain-str)
                                     (atomic-fxbox-fetch-add! *dfa-zero-gpu-ff-bytes* (string-length chain-str) (memory-order relaxed)))
                                   (let ((em2 (fx+ em1 (if (fx> (string-length chain-str) 0)
                                                         (fxmax 1 (fxquotient (fx+ (string-length chain-str) 3) 4))
                                                         0))))
                                     (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                                     (if (or (lr-structural-oracle-accepted? raw) (pair? rem-after))
                                       (values #t rem-after em2 1 lw-c? (lr-structural-oracle-accepted? raw))
                                       (let ((r-tgt (fx+ pos0 (fx- B 1))))
                                         (%recur-rewind-gdn! prog is-rec? pos0 B r-tgt)
                                         (gpu-prog-set-pos! prog r-tgt)
                                         (values #t (list (s32vector-ref tokB (fx- B 1))) em2 1 lw-c? #f))))))))
                            ;; Unique exact shortlist match with an ALTERNATIVE legal candidate `alt`!
                            ((and (pair? matches) (null? (cdr matches))
                                  (lr-structural-oracle-advance-lexeme! raw (car (car matches))))
                             (let* ((alt     (:- (car (car matches)) :string))
                                    (alt-rem (cdr (car matches)))
                                    (an      (string-length alt))
                                    (lw-a?   (and (fx> an 0) (%ident-char? (string-ref alt (fx- an 1)) #f)))
                                    (r-tgt   (spec-multi-field-rewind-pos pos0 B row-idx #t)))
                               (when (fx>= cp-sid 0) (%dfa-record-field-prior! prior-pfx cp-sid alt))
                               (%recur-rewind-gdn! prog is-rec? pos0 B r-tgt)
                               (gpu-prog-set-pos! prog r-tgt)
                               (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                               (emit-text-str! alt)
                               (values #t alt-rem
                                       (fx+ em-acc (fxmax 1 (fxquotient (fx+ an 3) 4)))
                                       1 lw-a? (lr-structural-oracle-accepted? raw))))
                            ;; Multi-hop candidate sharing first token `win-tid`: rewind to `pos0 + row-idx`
                            ;; so `%collapse-finite-literals!` finishes remaining hops cleanly!
                            (else
                             (let ((r-tgt (spec-multi-field-rewind-pos pos0 B row-idx #f)))
                               (%recur-rewind-gdn! prog is-rec? pos0 B r-tgt)
                               (gpu-prog-set-pos! prog r-tgt)
                               (%dfa-sync-open-kv! open-span-runner-opt has-open?)
                               (if (fx= idx 0)
                                 (values #f (list (s32vector-ref tokB row-idx)) 0 1 lw-cur #f)
                                 (values #t (list (s32vector-ref tokB row-idx)) em-acc 1 lw-cur #f))))))))))))
            (lambda () (graph-tape-set-shortlist! tenc old-b old-l))))))))

(def (%collapse-finite-literals! rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
                                 (vocab : :fixnum) (eos : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum)
                                 (fused-cap : :fixnum)
                                 (pending : :list) (first-in-tok : :fixnum) (lits : :list)
                                 (open-span-runner-opt #f) (has-open? : :boolean := #f))
  (let ((cands (map (lambda (s) (cons s (%dfa-encode-text-cached rt s))) lits)))
    (let hop-lp ((alive cands) (pend pending) (hop 0) (acc-r 0) (mwb 10000) (mmb 10000))
      (cond
        ((null? alive) (values #f "" pend acc-r 0 0 hop))
        ((or (null? (cdr alive)) (fx>= hop +nvpr-max-trie-hops+))
         (let ((w (car alive))) (values #t (car w) (append pend (cdr w)) acc-r mwb mmb hop)))
        (else
         (let* ((pfx   (%lists-common-prefix (map cdr alive)))
                (plen  (length pfx))
                (pend1 (if (fx> plen 0) (append pend pfx) pend))
                (alive1 (map (lambda (c) (cons (car c) (%drop-n (cdr c) plen))) alive))
                (ftoks (%dedup-fixnums (map (lambda (c) (let ((r (cdr c))) (if (pair? r) (car r) eos))) alive1))))
           (if (fx< (length ftoks) 2)
             (let ((w (car alive1))) (values #t (car w) (append pend1 (cdr w)) acc-r mwb mmb hop))
             (let-values (((ok-s? win-tid wb mb)
                           (%score-pending-shortlist! rt prog tenc b2 nops vocab sl-buf sl-cap fused-cap pend1 first-in-tok ftoks open-span-runner-opt has-open?)))
               (if (not ok-s?)
                 (values #f "" pend1 acc-r 0 0 hop)
                 (let* ((nr  (fx+ acc-r (ecc-prob-bp->risk-lcb-mnats wb)))
                        (next-alive
                         (let filt ((xs alive1) (out '()))
                           (if (null? xs) (reverse out)
                             (let* ((c (car xs)) (rem (cdr c)) (ft (if (pair? rem) (car rem) eos)))
                               (filt (cdr xs)
                                     (if (fx= ft win-tid)
                                       (cons (cons (car c) (if (pair? rem) (cdr rem) '())) out)
                                       out)))))))
                   (atomic-fxbox-fetch-add! *dfa-shortlist-hops* 1 (memory-order relaxed))
                   (hop-lp next-alive (if (fx= win-tid eos) '() (list win-tid))
                           (fx+ hop 1) nr (fxmin mwb wb) (fxmin mmb mb))))))))))))

;; ============================================================================
;; 2. `:gerbil-parser` LALR(1) State-Degree Collapse Execution Engine
;; ============================================================================

(def (%maybe-rewind-spec-open-kv! prog bk (pos0 : :fixnum) (body-toks : :fixnum)
                                  (open-span-runner-opt #f)) => :void
  (when (or (OpenSpanRunnerIface? open-span-runner-opt)
            (fx= (nd2-dfa-open-span-mode (decode-backend-recurrent? bk) #f) +nd2-open-mode-spec-kv-rewind+))
    (let* ((pos1 (:- (gpu-prog-pos prog) :fixnum))
           (tgt  (nd2-kv-rewind-pos pos0 pos1 body-toks)))
      (when (and (fx> pos1 tgt) (nd2-kv-rewind-in-bounds? pos0 pos1 body-toks))
        (when (%dfa-rewind-open-kv! prog open-span-runner-opt tgt)
          (atomic-fxbox-fetch-add! *dfa-spec-open-rewinds* 1 (memory-order relaxed))))))
  (void))

(def (%run-lr-open-str! rt prog bk (eos : :fixnum) (cur-tok : :fixnum)
                        (max-toks : :fixnum) (temp : :flonum) (seed : :fixnum)
                        (emit-text-str! : :procedure) (emit-token! : :procedure) (flush-wave! : :procedure)
                        (open-span-runner-opt #f) (warm-cont? : :boolean := #f))
  (let* ((stop? (make-atomic-box #f)) (toks-rev '()) (extra-rev '()) (tail-str "") (after-str "") (esc? #f) (closed? #f)
         (exact-tid -1) (close-tid -1) (slice-str "") (em-n 0)
         (pos0 (:- (gpu-prog-pos prog) :fixnum))
         (temp-milli (inexact->exact (round (fl* (flmax 0.0 temp) 1000.0))))
         (on-extra! (lambda (tid) (set! extra-rev (cons tid extra-rev))))
         (on-tok!
          (lambda (tid)
            (unless (atomic-box-ref stop?)
              (if (fx= tid eos)
                (atomic-box-try-set-once! stop? #t)
                (let* ((frag (:- (model-session-decode-tokens->string rt (list tid)) :string))
                       (n    (string-length frag)))
                  (let scan ((i 0) (e esc?))
                    (cond
                      ((fx>= i n)
                       (set! esc? e) (set! toks-rev (cons tid toks-rev))
                       (emit-token! tid) (set! em-n (fx+ em-n 1)))
                      (e (scan (fx+ i 1) #f))
                      ((char=? (string-ref frag i) #\\) (scan (fx+ i 1) #t))
                      ((char=? (string-ref frag i) #\")
                       (set! closed? #t) (set! em-n (fx+ em-n 1))
                       (set! close-tid tid)
                       (set! tail-str (substring frag 0 i))
                       (set! after-str (if (fx< (fx+ i 1) n) (substring frag (fx+ i 1) n) ""))
                       (if (fx= i (fx- n 1))
                         (begin (emit-token! tid) (set! exact-tid tid))
                         (let ((sl (substring frag 0 (fx+ i 1))))
                           (emit-text-str! sl) (set! slice-str sl)))
                       (atomic-box-try-set-once! stop? #t))
                      ((or (char=? (string-ref frag i) #\newline)
                           (char=? (string-ref frag i) #\return))
                       (atomic-box-try-set-once! stop? #t))
                      (else (scan (fx+ i 1) #f)))))))))
         (used-ws? (dfa-open-span-wave-session-admissible? temp-milli (OpenSpanRunnerIface? open-span-runner-opt) #t))
         (wvs
          (if used-ws?
            (:- (OpenSpanRunnerIface-run-span! open-span-runner-opt cur-tok (fxmax 1 max-toks) on-tok! flush-wave! (lambda () (atomic-box-ref stop?)) warm-cont? on-extra!) :fixnum)
            (let* ((snm (nd2-dfa-open-span-strategy-name (decode-backend-recurrent? bk) #f))
                   (eng (make-decode-engine (resolve-decode-strategy snm) bk))
                   (tel (decode-engine-run!
                          eng cur-tok (model-session-last-prompt-ids rt) (fxmax 1 max-toks) temp seed
                          on-tok! flush-wave! #f (lambda () (atomic-box-ref stop?)))))
              (:- (decode-telemetry-waves tel) :fixnum))))
         (pos1 (:- (gpu-prog-pos prog) :fixnum))
         (body-n (length toks-rev))
         (extra-toks (if (and used-ws? (fx>= close-tid 0) (pair? extra-rev)) (reverse extra-rev) '()))
         ;; `SG-9b`: Retain `tail-ctx` for BOTH exact `"` (`after-str = ""`) AND merged
         ;; delimiter tokens (`"\","`, `"search\","`) so the next LALR transition can keep
         ;; `close-tid` + matching `extra-toks` in KV without re-prefill or BPE fragmentation!
         (has-tail? (and used-ws? (fx>= close-tid 0))))
    (unless has-tail?
      (%maybe-rewind-spec-open-kv! prog bk pos0 body-n open-span-runner-opt))
    (unless closed? (emit-text-str! "\"") (set! em-n (fx+ em-n 1)))
    (flush-wave!)
    (let* ((prefix (:- (model-session-decode-tokens->string rt (reverse toks-rev)) :string))
           (body   (string-append prefix tail-str))
           (bn     (string-length body))
           (safe   (if (and (fx> bn 0) (char=? (string-ref body (fx- bn 1)) #\\))
                     (substring body 0 (fx- bn 1))
                     body))
           (npnd   (cond ((fx>= exact-tid 0) (list exact-tid))
                         ((fx> (string-length slice-str) 0) (%dfa-encode-text-cached rt slice-str))
                         (else (%dfa-encode-text-cached rt "\""))))
           (tail-ctx (and has-tail? (make-open-span-tail-ctx pos0 pos1 body-n close-tid after-str extra-toks slice-str))))
      (values (string-append "\"" safe "\"") npnd em-n wvs tail-ctx))))

(def (%run-lr-open-num! rt prog bk (eos : :fixnum) (cur-tok : :fixnum)
                        (max-toks : :fixnum) (temp : :flonum) (seed : :fixnum)
                        (emit-text-str! : :procedure) (emit-token! : :procedure) (flush-wave! : :procedure)
                        (open-span-runner-opt #f) (warm-cont? : :boolean := #f))
  (let* ((stop? (make-atomic-box #f)) (toks-rev '()) (slice-str "") (em-n 0) (seen-digit? #f)
         (pos0 (:- (gpu-prog-pos prog) :fixnum))
         (temp-milli (inexact->exact (round (fl* (flmax 0.0 temp) 1000.0))))
         (on-tok!
          (lambda (tid)
            (unless (atomic-box-ref stop?)
              (if (fx= tid eos)
                (atomic-box-try-set-once! stop? #t)
                (let* ((frag (:- (model-session-decode-tokens->string rt (list tid)) :string))
                       (n    (string-length frag)))
                  (let scan ((i 0) (dig? seen-digit?) (start 0))
                    (cond
                      ((fx>= i n)
                       (set! seen-digit? dig?)
                       (set! toks-rev (cons tid toks-rev))
                       (emit-token! tid) (set! em-n (fx+ em-n 1)))
                      ((and (not dig?) (char-whitespace? (string-ref frag i)))
                       (scan (fx+ i 1) #f (fx+ i 1)))
                      ((char-numeric? (string-ref frag i)) (scan (fx+ i 1) #t start))
                      (else
                       (when (and dig? (fx> i start))
                         (let ((sl (substring frag start i)))
                           (emit-text-str! sl) (set! slice-str sl) (set! em-n (fx+ em-n 1))))
                       (atomic-box-try-set-once! stop? #t)))))))))
         (wvs
          (if (dfa-open-span-wave-session-admissible? temp-milli (OpenSpanRunnerIface? open-span-runner-opt) #t)
            (:- (OpenSpanRunnerIface-run-span! open-span-runner-opt cur-tok (fxmax 1 (fxmin 16 max-toks)) on-tok! flush-wave! (lambda () (atomic-box-ref stop?)) warm-cont? #f) :fixnum)
            (let* ((snm (nd2-dfa-open-span-strategy-name (decode-backend-recurrent? bk) #f))
                   (eng (make-decode-engine (resolve-decode-strategy snm) bk))
                   (tel (decode-engine-run!
                          eng cur-tok (model-session-last-prompt-ids rt) (fxmax 1 (fxmin 16 max-toks)) temp seed
                          on-tok! flush-wave! #f (lambda () (atomic-box-ref stop?)))))
              (:- (decode-telemetry-waves tel) :fixnum)))))
    (%maybe-rewind-spec-open-kv! prog bk pos0 (length toks-rev) open-span-runner-opt)
    (flush-wave!)
    (let* ((raw0 (string-append (:- (model-session-decode-tokens->string rt (reverse toks-rev)) :string) slice-str))
           (rn   (string-length raw0))
           (s0   (let lp ((i 0)) (if (and (fx< i rn) (char-whitespace? (string-ref raw0 i))) (lp (fx+ i 1)) i)))
           (raw  (substring raw0 s0 rn))
           (npnd (if (fx> (string-length slice-str) 0) (%dfa-encode-text-cached rt slice-str) '())))
      (values raw npnd em-n wvs))))

(def (%ident-char? (c : :char) (first? : :boolean)) => :boolean
  (if first?
    (or (char-alphabetic? c) (char=? c #\_))
    (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-))))

;; Stage C3 (`SG-2`): Open `:gerbil-parser` Identifier lexeme (`ident` / `identifier`)
;; for typed DSLs (`plan-dsl`, `sexpr-code`, ANTLR4 grammars).
(def (%run-lr-open-ident! rt prog bk (eos : :fixnum) (cur-tok : :fixnum)
                          (max-toks : :fixnum) (temp : :flonum) (seed : :fixnum)
                          (emit-text-str! : :procedure) (emit-token! : :procedure) (flush-wave! : :procedure)
                          (open-span-runner-opt #f) (warm-cont? : :boolean := #f))
  (let* ((stop? (make-atomic-box #f)) (toks-rev '()) (slice-str "") (em-n 0) (seen-any? #f) (first-bad #f)
         (pos0 (:- (gpu-prog-pos prog) :fixnum))
         (temp-milli (inexact->exact (round (fl* (flmax 0.0 temp) 1000.0))))
         (on-tok!
          (lambda (tid)
            (unless (atomic-box-ref stop?)
              (if (fx= tid eos)
                (begin (unless seen-any? (set! first-bad (cons tid "<eos>")))
                       (atomic-box-try-set-once! stop? #t))
                (let* ((frag (:- (model-session-decode-tokens->string rt (list tid)) :string))
                       (n    (string-length frag)))
                  (let scan ((i 0) (any? seen-any?) (start 0))
                    (cond
                      ((fx>= i n)
                       (set! seen-any? any?)
                       (set! toks-rev (cons tid toks-rev))
                       (emit-token! tid) (set! em-n (fx+ em-n 1)))
                      ((and (not any?) (char-whitespace? (string-ref frag i)))
                       (scan (fx+ i 1) #f (fx+ i 1)))
                      ((%ident-char? (string-ref frag i) (not any?))
                       (scan (fx+ i 1) #t start))
                      (else
                       (if (and any? (fx> i start))
                         (let ((sl (substring frag start i)))
                           (emit-text-str! sl) (set! slice-str sl) (set! em-n (fx+ em-n 1)))
                         (unless any? (set! first-bad (cons tid frag))))
                       (atomic-box-try-set-once! stop? #t)))))))))
         (wvs
          (if (dfa-open-span-wave-session-admissible? temp-milli (OpenSpanRunnerIface? open-span-runner-opt) #t)
            (:- (OpenSpanRunnerIface-run-span! open-span-runner-opt cur-tok (fxmax 1 (fxmin 12 max-toks)) on-tok! flush-wave! (lambda () (atomic-box-ref stop?)) warm-cont? #f) :fixnum)
            (let* ((snm (nd2-dfa-open-span-strategy-name (decode-backend-recurrent? bk) #f))
                   (eng (make-decode-engine (resolve-decode-strategy snm) bk))
                   (tel (decode-engine-run!
                          eng cur-tok (model-session-last-prompt-ids rt) (fxmax 1 (fxmin 12 max-toks)) temp seed
                          on-tok! flush-wave! #f (lambda () (atomic-box-ref stop?)))))
              (:- (decode-telemetry-waves tel) :fixnum)))))
    (%maybe-rewind-spec-open-kv! prog bk pos0 (length toks-rev) open-span-runner-opt)
    (flush-wave!)
    (let* ((raw0 (string-append (:- (model-session-decode-tokens->string rt (reverse toks-rev)) :string) slice-str))
           ;; Trim leading whitespace so LALR lexeme advances cleanly on `identifier`
           (rn   (string-length raw0))
           (s0   (let lp ((i 0)) (if (and (fx< i rn) (char-whitespace? (string-ref raw0 i))) (lp (fx+ i 1)) i)))
           (raw  (substring raw0 s0 rn))
           (npnd (if (fx> (string-length slice-str) 0) (%dfa-encode-text-cached rt slice-str) '())))
      (when (and (fx= (string-length raw) 0) first-bad)
        (display (string-append "[open-ident-empty] cur=" (number->string cur-tok) " bad=" (number->string (car first-bad)) " frag=" (cdr first-bad) "\n") (current-error-port))
        (force-output (current-error-port)))
      (values raw npnd em-n wvs))))

;; Exact LR(1) stack-aware literal filter: prunes LR(0) merged FOLLOW terminals
;; that are illegal under the live parser stack (`lr-structural-oracle-fork` O(1)),
;; collapsing false multi-way states on reused nonterminals back into 0-DRAM forced steps!
(def (%filter-stack-legal-lits raw (lits : :list)) => :list
  (let lp ((xs lits) (acc '())) => :list
    (if (null? xs)
      (reverse acc)
      (let ((lit (:- (car xs) :string)))
        (let-values (((_if fk) (lr-structural-oracle-fork raw)))
          (lp (cdr xs)
              (if (and fk (lr-structural-oracle-advance-lexeme! fk lit))
                (cons lit acc)
                acc)))))))

(def (%advance-lr-forced-chain! snap raw (max-steps : :fixnum)) => :string
  (let ((out (open-output-string)))
    (let lp ((steps 0) (prev-word? #f))
      (if (or (fx>= steps max-steps) (lr-structural-oracle-accepted? raw))
        (get-output-string out)
        (let* ((sid   (lr-structural-oracle-state raw))
               (exp   (grammar-snapshot-state-expectation snap sid))
               (fl0   (and (lr-state-expectation? exp) (lr-state-expectation-forced-literal exp)))
               (fl    (cond
                        ((and (string? fl0) (fx> (string-length fl0) 0)) fl0)
                        ((and (lr-state-expectation? exp)
                              (null? (lr-state-expectation-token-kinds exp))
                              (pair? (lr-state-expectation-literals exp)))
                         (let ((leg (%filter-stack-legal-lits raw (lr-state-expectation-literals exp))))
                           (and (pair? leg) (null? (cdr leg)) (car leg))))
                        (else #f))))
          (if (and (string? fl) (fx> (string-length fl) 0)
                   (lr-structural-oracle-advance-lexeme! raw fl))
            (let* ((fn    (string-length fl))
                   (st-w? (%ident-char? (string-ref fl 0) #t))
                   (en-w? (or (%ident-char? (string-ref fl (fx- fn 1)) #f)
                              (char=? (string-ref fl (fx- fn 1)) #\;))))
              (when (and prev-word? st-w?) (write-char #\space out))
              (display fl out)
              (lp (fx+ steps 1) en-w?))
            (get-output-string out)))))))

(def (%run-lr-structural-stream! rt prog bk snap (max-risk : :fixnum)
                                 (first-in-tok : :fixnum) (max-toks : :fixnum)
                                 (temp : :flonum) (seed : :fixnum) (t0 : :flonum)
                                 (emit-text-str! : :procedure) (emit-token! : :procedure)
                                 (flush-wave! : :procedure)
                                 (open-span-runner-opt #f))
  (let* ((tenc  (if (and (vector? rt) (fx> (vector-length rt) 14) (graph-tape-encoder? (vector-ref rt 14)))
                  (:- (vector-ref rt 14) graph-tape-encoder)
                  (make-metal-tape-encoder prog)))
         (vocab (:- (model-session-vocab-size rt) :fixnum))
         (b2    (%find-lmhead-blk-val-buf prog))
         (nops  (:- (gpu-prog-op-count prog) :fixnum))
         (eoss  (model-session-eos-ids rt))
         (eos   (if (and (pair? eoss) (fixnum? (car eoss))) (car eoss) -1))
         (sl-cap (fxmin vocab (fx* +nvpr-max-shortlist-branch+ 16)))
         (sl-buf (%dfa-ensure-shortlist-buf! prog sl-cap))
         (sl-cap-1f (%dfa-fused-cap prog 1))
         (fused-cap (%dfa-fused-cap prog 3))
         (has-open? (%snap-has-open-kinds? snap))
         (pids   (with-catch (lambda (_e) '()) (lambda () (model-session-last-prompt-ids rt))))
         (prompt-str (if (pair? pids)
                       (with-catch (lambda (_e) "")
                         (lambda () (:- (model-session-decode-tokens->string rt pids) :string)))
                       ""))
         (prompt-norm    (%norm-sep-lc prompt-str))
         (prompt-compact (%strip-seps-lc prompt-str))
         (prior-pfx      (if (pair? pids)
                           (string-append (grammar-turn-snapshot-grammar-digest snap) ":"
                                          (adaptive-kv-prompt-prefix-key pids))
                           ""))
         (bpe   (make-closure-bpe-codec-iface
                  (lambda (s) (model-session-encode-text rt s))
                  (lambda (ts) (model-session-decode-tokens->string rt ts)))))
    ;; `SG-8c` + `SG-9a`: For grammars with open-class lexemes (`str`/`number`/`ident`), ground
    ;; the freshly prefilled prompt into DFlash ONCE at turn entry BEFORE Stage B overwrites
    ;; `tap_mh_f16`. Certificate switching is strictly phase-scoped via `%with-phase-cert` so
    ;; Stage B stays `ZeroUlpExact` while Stage C open spans keep `ecc-structural-decode-cert-rank`!
    (when (and has-open? (OpenSpanRunnerIface? open-span-runner-opt))
      (OpenSpanRunnerIface-init-prompt! open-span-runner-opt))
    (let-values (((_iface raw) (make-lr-structural-oracle-iface snap bpe)))
        (let lp ((pending (list first-in-tok)) (emitted 0) (full-wvs 0)
                 (cum-risk 0) (min-wb 10000) (min-mb 10000) (esc? #f) (open-fidx 0) (last-word? #f) (tail-ctx #f))
          (if (or (lr-structural-oracle-accepted? raw) (fx>= emitted max-toks))
            (begin (flush-wave!) (%done-vec emitted full-wvs min-wb min-mb cum-risk max-risk esc? t0))
            ;; Stage A (`NVPR-T21`): LALR(1) Forced-Literal Chain (`0` GPU waves!)
            (let* ((chain0 (%advance-lr-forced-chain! snap raw 64))
                   (clen0  (string-length chain0))
                   (sep-a? (and last-word? (fx> clen0 0) (%ident-char? (string-ref chain0 0) #t)))
                   (chain  (if sep-a? (string-append " " chain0) chain0))
                   (clen   (string-length chain))
                   (lw1?   (if (fx> clen 0) (%ident-char? (string-ref chain (fx- clen 1)) #f) last-word?)))
              (when (fx> clen 0)
                (emit-text-str! chain)
                (atomic-fxbox-fetch-add! *dfa-zero-gpu-ff-bytes* clen (memory-order relaxed)))
              (let ((em1 (fx+ emitted (if (fx> clen 0) (fxmax 1 (fxquotient (fx+ clen 3) 4)) 0))))
                (if (or (lr-structural-oracle-accepted? raw) (fx>= em1 max-toks))
                  (begin (flush-wave!) (%done-vec em1 full-wvs min-wb min-mb cum-risk max-risk esc? t0))
                  ;; `SG-6b` + `SG-8c` + `SG-9b/c` Canonical Merged-Delimiter Tail Retention &
                  ;; Contiguous Forced-Chain + Opening-Quote Encoding:
                  ;; 1. If `tail-ctx` holds verified `[close-tid . extra-toks]` (handling BOTH exact `"`
                  ;;    and merged SentencePiece `"\","` / `"search\","`!), retain every verified token
                  ;;    whose decoded text matches `target-str = chain ++ (if is-str? "\"" "")` in-place
                  ;;    in KV (`0` re-prefill, `0` BPE fragmentation), failing closed on suffix mismatch.
                  ;; 2. When no `tail-ctx` precedes Stage C1 (`str`), encode `chain ++ "\""` contiguously
                  ;;    so canonical `":\""` is preserved as the `DFlash` anchor token.
                  (let* ((exp     (grammar-snapshot-state-expectation snap (lr-structural-oracle-state raw)))
                         (raw-l   (if (lr-state-expectation? exp) (lr-state-expectation-literals exp) '()))
                         (kinds   (if (lr-state-expectation? exp) (lr-state-expectation-token-kinds exp) '()))
                         (is-str? (and (pair? kinds) (memq 'str kinds) #t))
                         (target-str (if is-str? (string-append chain "\"") chain))
                         (tlen    (string-length target-str))
                         (oq-toks (if is-str? (%dfa-encode-text-cached rt "\"") '())))
                    (let-values (((pend1 q-in-pend?)
                                  (if (open-span-tail-ctx? tail-ctx)
                                    (using (tc tail-ctx :- open-span-tail-ctx)
                                      (let* ((p0   tc.pos0)
                                             (p1   tc.pos1)
                                             (bn   tc.body-n)
                                             (ctid tc.close-tid)
                                             (astr tc.after-str)
                                             (xtok tc.extra-toks)
                                             (sl-s tc.slice-str)
                                             (alen (string-length astr))
                                             (aok? (%str-starts-with-at? target-str 0 astr)))
                                        (if (open-span-merged-tail-admissible? alen tlen aok?)
                                          ;; `ctid` ALREADY covers `astr` in KV! Greedily match `xtok` against `target-str[alen..]`.
                                          (let match-lp ((xs xtok) (off alen) (ret-x 0) (last-t ctid))
                                            (let ((done?
                                                   (or (null? xs) (fx>= off tlen)
                                                       (let* ((t  (:- (car xs) :fixnum))
                                                              (pc (:- (model-session-decode-tokens->string rt (list t)) :string))
                                                              (pl (string-length pc)))
                                                         (not (and (fx> pl 0) (%str-starts-with-at? target-str off pc)))))))
                                              (if (not done?)
                                                (let* ((t  (:- (car xs) :fixnum))
                                                       (pc (:- (model-session-decode-tokens->string rt (list t)) :string)))
                                                  (match-lp (cdr xs) (fx+ off (string-length pc)) (fx+ ret-x 1) t))
                                                (let ((rtgt (open-span-merged-rewind-target-pos p0 bn 1 ret-x p1)))
                                                  (if (fx>= off tlen)
                                                    ;; Entire `target-str` (`chain` + opening `"`) ALREADY verified in KV!
                                                    (let ((rtgt1 (fxmax (fx+ p0 1) (fx- rtgt 1))))
                                                      (when (fx> p1 rtgt1) (%dfa-rewind-open-kv! prog open-span-runner-opt rtgt1))
                                                      (values (list last-t) is-str?))
                                                    ;; Retained `ctid` + `ret-x` verified tokens; encode ONLY unmatched suffix contiguously!
                                                    (let* ((rem-s (substring target-str off tlen))
                                                           (rem-t (%dfa-encode-text-cached rt rem-s)))
                                                      (when (fx> p1 rtgt) (%dfa-rewind-open-kv! prog open-span-runner-opt rtgt))
                                                      (if (pair? rem-t)
                                                        (values rem-t is-str?)
                                                        (let ((rtgt1 (fxmax (fx+ p0 1) (fx- rtgt 1))))
                                                          (when (fx> p1 rtgt1) (%dfa-rewind-open-kv! prog open-span-runner-opt rtgt1))
                                                          (values (list last-t) is-str?)))))))))
                                          ;; Fail-closed rewind on suffix mismatch (`SG-9b` Counterexample 4):
                                          ;; re-encode closing slice/quote + `target-str` contiguously!
                                          (let* ((q-pfx (if (fx> (string-length sl-s) 0) sl-s "\""))
                                                 (re-s  (string-append q-pfx target-str)))
                                            (%maybe-rewind-spec-open-kv! prog bk p0 bn open-span-runner-opt)
                                            (values (%dfa-encode-text-cached rt re-s) is-str?)))))
                                    ;; No `tail-ctx`: `SG-9c` contiguous `chain ++ "\""` canonical BPE encode for Stage C1!
                                    (if (open-span-contiguous-chain-encode? is-str? #f clen)
                                      (values (append pending (%dfa-encode-text-cached rt target-str)) #t)
                                      (let ((ctoks (if (fx> clen 0) (%dfa-encode-text-cached rt chain) '())))
                                        (values (if (fx> clen 0) (append pending ctoks) pending) #f))))))
                      (let ((lits (if (and (null? kinds) (pair? raw-l) (pair? (cdr raw-l)))
                                    (%filter-stack-legal-lits raw raw-l)
                                    raw-l)))
                        (cond
                          ;; Stage B (`NVPR-T7/T8/T22` + `EC-3` + `SG-1` + `SG-6a` + `SG-8a/b`):
                          ;; Try Multi-Field Speculative Lookahead in ONE `B <= fused-cap` wave first,
                          ;; falling back seamlessly to exact `mg_lmhead_shortlist` on recurrent/mismatch!
                          ((and (null? kinds) (pair? lits)
                                (eq? (nvpr-dfa-state-collapse-action
                                       (length lits) +nvpr-max-shortlist-branch+
                                       (fxmin cum-risk max-risk) max-risk 0 #t)
                                     +nvpr-dfa-action-shortlist-collapse+))
                           (let* ((sid-b     (lr-structural-oracle-state raw))
                                  (all-word? (and lw1?
                                                  (let chk ((xs lits))
                                                    (or (null? xs)
                                                        (let ((s (:- (car xs) :string)))
                                                          (and (fx> (string-length s) 0)
                                                               (%ident-char? (string-ref s 0) #t)
                                                               (chk (cdr xs))))))))
                                  (pend-b    (if all-word? (append pend1 (%dfa-encode-text-cached rt " ")) pend1)))
                             (when all-word? (emit-text-str! " "))
                             (let-values (((spec-ok? spec-pend spec-em spec-wv spec-lw? _spec-acc?)
                                           (if (and (not (gpu-prog-oopp-compacted? prog)) (fl<= temp 1e-4))
                                             (%try-spec-multi-field-wave!
                                               rt prog tenc b2 nops vocab sl-buf sl-cap fused-cap snap raw
                                               prompt-norm prompt-compact prior-pfx pend-b first-in-tok lits
                                               (if all-word? #f lw1?) emit-text-str! open-span-runner-opt has-open?
                                               (decode-backend-recurrent? bk))
                                             (values #f pend-b 0 0 lw1? #f))))
                               (if spec-ok?
                                 (lp spec-pend (fx+ em1 spec-em) (fx+ full-wvs spec-wv)
                                     cum-risk min-wb min-mb esc? open-fidx spec-lw? #f)
                                 (let-values (((ok-b? win-lit next-pend add-r b-wb b-mb _h)
                                               (%collapse-finite-literals!
                                                 rt prog tenc b2 nops vocab eos sl-buf sl-cap sl-cap-1f
                                                 spec-pend first-in-tok lits open-span-runner-opt has-open?)))
                                   (if (or (not ok-b?) (not (lr-structural-oracle-advance-lexeme! raw win-lit)))
                                     (%fail-vec t0)
                                     (let* ((nxt-r (fx+ cum-risk add-r)) (over? (fx> nxt-r max-risk))
                                            (wn    (string-length win-lit))
                                            (lw2?  (and (fx> wn 0) (%ident-char? (string-ref win-lit (fx- wn 1)) #f))))
                                       (%dfa-record-field-prior! prior-pfx sid-b win-lit)
                                       (when (and over? (not esc?))
                                         (atomic-fxbox-fetch-add! *dfa-fano-escapes* 1 (memory-order relaxed)))
                                       (emit-text-str! win-lit)
                                       (lp next-pend (fx+ em1 (fxmax 1 (fxquotient (fx+ wn 3) 4)))
                                           (fx+ full-wvs (fx+ spec-wv _h)) nxt-r (fxmin min-wb b-wb) (fxmin min-mb b-mb)
                                           (or esc? over?) open-fidx lw2? #f))))))))
                          ;; Stage C1: Open JSON/DSL String (`(str)`) with `SG-6b` + `SG-8c` + `SG-9b/c`
                          ((memq 'str kinds)
                           (emit-text-str! "\"")
                           (let* ((p-str (if q-in-pend? pend1 (append pend1 oq-toks)))
                                  (cur-t (%flush-pending-to-cur-tok! rt prog p-str first-in-tok open-span-runner-opt has-open?))
                                  (wc?   (structured-open-span-warm-continue? open-fidx)))
                             (let-values (((lex npnd on owvs tctx)
                                           (%run-lr-open-str! rt prog bk eos cur-t (fx- max-toks em1)
                                                              temp seed emit-text-str! emit-token! flush-wave!
                                                              open-span-runner-opt wc?)))
                               (when (fx> on 0) (atomic-fxbox-fetch-add! *dfa-open-span-toks* on (memory-order relaxed)))
                               (if (lr-structural-oracle-advance-lexeme! raw lex)
                                 (lp npnd (fx+ em1 on) (fx+ full-wvs owvs) cum-risk min-wb min-mb esc? (fx+ open-fidx 1) #f tctx)
                                 (%fail-vec t0)))))
                          ;; Stage C2: Open Number (`(number)` / `(num)`)
                          ((or (memq 'number kinds) (memq 'num kinds))
                           (let ((cur-t (%flush-pending-to-cur-tok! rt prog pend1 first-in-tok open-span-runner-opt has-open?))
                                 (wc?   (structured-open-span-warm-continue? open-fidx)))
                             (let-values (((lex npnd on owvs)
                                           (%run-lr-open-num! rt prog bk eos cur-t (fx- max-toks em1)
                                                              temp seed emit-text-str! emit-token! flush-wave!
                                                              open-span-runner-opt wc?)))
                               (when (fx> on 0) (atomic-fxbox-fetch-add! *dfa-open-span-toks* on (memory-order relaxed)))
                               (if (and (fx> (string-length lex) 0) (lr-structural-oracle-advance-lexeme! raw lex))
                                 (lp npnd (fx+ em1 on) (fx+ full-wvs owvs) cum-risk min-wb min-mb esc? (fx+ open-fidx 1) #t #f)
                                 (%fail-vec t0)))))
                          ;; Stage C3 (`SG-2` + `SG-6`): Open Identifier (`(ident)` / `(identifier)`)
                          ;; Feed `pend1` directly (ZERO out-of-distribution isolated `" "` token!) so
                          ;; SentencePiece predicts natural `▁ident` (`" verify"`), trimming whitespace for LALR.
                          ((or (memq 'ident kinds) (memq 'identifier kinds))
                           (let ((cur-t (%flush-pending-to-cur-tok! rt prog pend1 first-in-tok open-span-runner-opt has-open?))
                                 (wc?   (structured-open-span-warm-continue? open-fidx)))
                             (let-values (((lex npnd on owvs)
                                           (%run-lr-open-ident! rt prog bk eos cur-t (fx- max-toks em1)
                                                                temp seed emit-text-str! emit-token! flush-wave!
                                                                open-span-runner-opt wc?)))
                               (when (fx> on 0) (atomic-fxbox-fetch-add! *dfa-open-span-toks* on (memory-order relaxed)))
                               (if (and (fx> (string-length lex) 0) (lr-structural-oracle-advance-lexeme! raw lex))
                                 (lp npnd (fx+ em1 on) (fx+ full-wvs owvs) cum-risk min-wb min-mb esc? (fx+ open-fidx 1) #t #f)
                                 (%fail-vec t0)))))
                          ;; Fail closed on any unhandled LALR state (ZERO unconstrained fallback!)
                          (else
                           (atomic-fxbox-fetch-add! *dfa-faults* 1 (memory-order relaxed))
                           (%fail-vec t0))))))))))))))

;; ============================================================================
;; 3. Public Entry Point
;; ============================================================================

(def (slot-dfa-run-stream! rt prog bk (strat-nm : :string)
                           (first-in-tok : :fixnum) (max-toks : :fixnum)
                           (temp : :flonum) (seed : :fixnum)
                           (emit-text-str! : :procedure) (emit-token! : :procedure)
                           (flush-wave! : :procedure)
                           (open-span-runner-opt #f))
  (let ((t0 (%now-ms)))
    (with-catch
      (lambda (e) (%record-dfa-fault! e) (%fail-vec t0))
      (lambda ()
        (let-values (((ok-p? max-risk _min-margin kind-str payload) (slot-dfa-parse-strategy strat-nm)))
          (let ((snap (and ok-p? (slot-dfa-normalize-and-compile-lr-snapshot kind-str payload))))
            (if (grammar-turn-snapshot? snap)
              (%run-lr-structural-stream!
                rt prog bk snap max-risk first-in-tok max-toks temp seed t0
                emit-text-str! emit-token! flush-wave! open-span-runner-opt)
              (%fail-vec t0))))))))
