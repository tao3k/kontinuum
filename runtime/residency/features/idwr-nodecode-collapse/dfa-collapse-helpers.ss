;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; DFA structural collapse shortlist scoring and open-span KV synchronization helpers.

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-try-set-once!)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law persistent-shortlist-buf-reusable?)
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
                 gpu-prog-write-u32! gpu-prog-read-f32! gpu-prog-wait-ticket!
                 gpu-prog-release-tickets!)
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

(export #t)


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

;; `SG-8a` + Dynamic fused forced-prefix + shortlist batch ceiling derived strictly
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

;; `B2`: Exact 0-ULP GDN recurrent state conservation helper for multi-field rewinds.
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
            (fx< vocab 64))
      0
      (let* ((sl-cap (fxmin vocab (fx* +nvpr-max-shortlist-branch+ 16)))
             (sl-buf (%dfa-ensure-shortlist-buf! prog sl-cap)))
        (cond
          ((fx< sl-buf 0) 0)
          ((not (pre-wired-expert-slab-driver-inram-strided? pdrv)) 1)
          (else
           (let ((tot 0))
             (dynamic-wind
               (lambda () (graph-tape-set-shortlist! tenc sl-buf 64))
               (lambda ()
                 (for-each
                   (lambda (bw)
                     (parameterize ((current-fused-prefill-spine-row (fx- bw 1)))
                       (set! tot (fx+ tot (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                            pdrv tenc (list bw) '(64))))))
                   '(4 8 16)))
               (lambda () (graph-tape-clear-shortlist! tenc)))
             tot)))))))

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
  (let* ((cur  (concurrent-table-ref +dfa-shortlist-buf-cache+ prog #f))
         (bid0 (if (pair? cur) (:- (car cur) :fixnum) -1))
         (cap0 (if (pair? cur) (:- (cdr cur) :fixnum) 0)))
    (if (persistent-shortlist-buf-reusable? bid0 cap0 sl-cap)
      bid0
      (let ((bid (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 16 sl-cap) 4) 0)))
        (when (fx>= bid 0)
          (concurrent-table-set! +dfa-shortlist-buf-cache+ prog (cons bid sl-cap))
          (when (fx>= bid0 0) (gpu-prog-free-buf! prog bid0)))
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
;; non-root shortlist waves (`lm-off = B-1`, `row_j > 0`) and forced-prefix delta
;; prefills (`tap_mh_f16` grounding) execute strictly under `ZeroUlpExactCert.` on In-RAM
;; strided backends via `dynamic-wind`, automatically restoring the turn's decode certificate
;; (`BoundedKlCert.` -> `Row 0` 0-ULP exact, 16K `FR-Spec` LM-Head, `lane 0` `tau`) for !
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
                         (_rt  (when (fx>= tk 0) (gpu-prog-release-tickets! prog)))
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

