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
                 grammar-turn-snapshot? lr-state-expectation?
                 lr-state-expectation-literals lr-state-expectation-token-kinds
                 lr-state-expectation-forced-literal grammar-snapshot-state-expectation)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
                 make-closure-bpe-codec-iface make-lr-structural-oracle-iface
                 lr-structural-oracle-state lr-structural-oracle-accepted?
                 lr-structural-oracle-fork lr-structural-oracle-advance-lexeme!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 ecc-structural-decode-cert-rank
                 ecc-fused-forced-prefix-batch-cap
                 structured-open-span-warm-continue?)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 current-fused-prefill-spine-row)
        (only-in :tao3k/kontinuum/std/lease/holedag-mcone-nodecode-closure
                 +nd2-open-mode-spec-kv-rewind+
                 nd2-dfa-open-span-mode nd2-dfa-open-span-strategy-name
                 nd2-kv-rewind-pos nd2-kv-rewind-in-bounds?)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-op-count gpu-prog-pos gpu-prog-set-pos! gpu-prog-read-op
                 gpu-prog-ensure-batch-capacity!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-u32! gpu-prog-read-f32! gpu-prog-wait-ticket!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator make-metal-tape-encoder)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder graph-tape-encoder?
                 graph-tape-encoder-shortlist-buf-id
                 graph-tape-encoder-shortlist-len graph-tape-set-shortlist!
                 graph-tape-submit-range!)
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
  (vector (fxmax 1 em) wvs
          (if (fx= mwb 10000) 10000 mwb)
          (if (fx= mmb 10000) 10000 mmb)
          (if (and (not esc?) (fx<= cum-r max-r)) 100 0)
          (inexact->exact (round (- (%now-ms) t0))) #f #f))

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

(def (%flush-pending-to-cur-tok! rt (pending : :list) (fallback-tok : :fixnum)) => :fixnum
  (let ((plen (length pending)))
    (cond
      ((fx> plen 1) (model-session-prefill-delta! rt (%take-n pending (fx- plen 1)))
                    (:- (list-ref pending (fx- plen 1)) :fixnum))
      ((fx= plen 1) (:- (car pending) :fixnum))
      (else fallback-tok))))

(def (%score-pending-shortlist! rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
                                (vocab : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum)
                                (pend-toks : :list) (fallback-tok : :fixnum) (tok-list : :list))
  (let* ((cnt  (length tok-list))
         (v-sh (ecc-shortlist-stride-padded-len cnt vocab)))
    (if (or (fx< b2 0) (fx<= nops 0) (fx<= v-sh 0) (fx< cnt 2) (fx< sl-buf 0) (fx> v-sh sl-cap))
      (values #f -1 0 0)
      (let* ((raw-p  (if (pair? pend-toks) pend-toks (list fallback-tok)))
             (raw-n  (length raw-p))
             ;; `SG-1`: Keep fused forced-prefix + tail-only shortlist strictly within the
             ;; `B <= 16` coalesced `BoundedKl` wave-union indirect fastpath (`ecc-fused-forced-prefix-batch-cap`).
             (f-cap  (ecc-fused-forced-prefix-batch-cap raw-n 16))
             (eff-p  (if (fx> raw-n f-cap)
                       (let ((pre-n (fx- raw-n f-cap)))
                         (model-session-prefill-delta! rt (%take-n raw-p pre-n))
                         (%drop-n raw-p pre-n))
                       raw-p))
             (B      (length eff-p))
             (fused? (dfa-fused-forced-shortlist-admissible? B cnt vocab))
             (sl-u32 (make-u32vector v-sh 0))
             (tokB   (make-s32vector B 0))
             (outB   (make-s32vector B -1))
             (st4    (make-u32vector 4 0))
             (logits (make-f32vector cnt 0.0)))
        (let fill-p ((i 0) (xs eff-p))
          (when (pair? xs)
            (s32vector-set! tokB i (:- (car xs) :fixnum))
            (fill-p (fx+ i 1) (cdr xs))))
        (let fill ((j 0) (xs tok-list))
          (when (pair? xs)
            (let ((tid (:- (car xs) :fixnum)) (base (fx* j 16)))
              (do ((k 0 (fx+ k 1))) ((fx>= k 16)) (u32vector-set! sl-u32 (fx+ base k) tid)))
            (fill (fx+ j 1) (cdr xs))))
        (when fused? (gpu-prog-ensure-batch-capacity! prog B))
        (gpu-prog-write-u32! prog sl-buf 0 sl-u32 v-sh)
        (let ((old-b (graph-tape-encoder-shortlist-buf-id tenc))
              (old-l (graph-tape-encoder-shortlist-len tenc)))
          (dynamic-wind
            (lambda () (graph-tape-set-shortlist! tenc sl-buf v-sh))
            (lambda ()
              (let* ((pos0 (:- (gpu-prog-pos prog) :fixnum))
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
                    (gpu-prog-read-f32! prog b2 0 logits cnt)
                    (let-values (((wi wb rb) (%logits->winner-bp logits cnt)))
                      (values #t (:- (list-ref tok-list wi) :fixnum) wb (fxmax 0 (fx- wb rb))))))))
            (lambda () (graph-tape-set-shortlist! tenc old-b old-l))))))))

(def (%collapse-finite-literals! rt prog (tenc : graph-tape-encoder) (b2 : :fixnum) (nops : :fixnum)
                                 (vocab : :fixnum) (eos : :fixnum) (sl-buf : :fixnum) (sl-cap : :fixnum)
                                 (pending : :list) (first-in-tok : :fixnum) (lits : :list))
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
                           (%score-pending-shortlist! rt prog tenc b2 nops vocab sl-buf sl-cap pend1 first-in-tok ftoks)))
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

(def (%maybe-rewind-spec-open-kv! prog bk (pos0 : :fixnum) (body-toks : :fixnum)) => :void
  (when (fx= (nd2-dfa-open-span-mode (decode-backend-recurrent? bk) #f) +nd2-open-mode-spec-kv-rewind+)
    (let* ((pos1 (:- (gpu-prog-pos prog) :fixnum))
           (tgt  (nd2-kv-rewind-pos pos0 pos1 body-toks)))
      (when (and (fx> pos1 tgt) (nd2-kv-rewind-in-bounds? pos0 pos1 body-toks))
        (gpu-prog-set-pos! prog tgt)
        (atomic-fxbox-fetch-add! *dfa-spec-open-rewinds* 1 (memory-order relaxed)))))
  (void))

(def (%run-lr-open-str! rt prog bk (eos : :fixnum) (cur-tok : :fixnum)
                        (max-toks : :fixnum) (temp : :flonum) (seed : :fixnum)
                        (emit-text-str! : :procedure) (emit-token! : :procedure) (flush-wave! : :procedure)
                        (open-span-runner-opt #f) (warm-cont? : :boolean := #f))
  (let* ((stop? (make-atomic-box #f)) (toks-rev '()) (tail-str "") (esc? #f) (closed? #f)
         (exact-tid -1) (slice-str "") (em-n 0)
         (pos0 (:- (gpu-prog-pos prog) :fixnum))
         (temp-milli (inexact->exact (round (fl* (flmax 0.0 temp) 1000.0))))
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
                       (set! tail-str (substring frag 0 i))
                       (if (fx= i (fx- n 1))
                         (begin (emit-token! tid) (set! exact-tid tid))
                         (let ((sl (substring frag 0 (fx+ i 1))))
                           (emit-text-str! sl) (set! slice-str sl)))
                       (atomic-box-try-set-once! stop? #t))
                      ((or (char=? (string-ref frag i) #\newline)
                           (char=? (string-ref frag i) #\return))
                       (atomic-box-try-set-once! stop? #t))
                      (else (scan (fx+ i 1) #f)))))))))
         (wvs
          (if (dfa-open-span-wave-session-admissible? temp-milli (procedure? open-span-runner-opt) #t)
            (:- (open-span-runner-opt cur-tok (fxmax 1 max-toks) on-tok! flush-wave! (lambda () (atomic-box-ref stop?)) warm-cont?) :fixnum)
            (let* ((snm (nd2-dfa-open-span-strategy-name (decode-backend-recurrent? bk) #f))
                   (eng (make-decode-engine (resolve-decode-strategy snm) bk))
                   (tel (decode-engine-run!
                          eng cur-tok (model-session-last-prompt-ids rt) (fxmax 1 max-toks) temp seed
                          on-tok! flush-wave! #f (lambda () (atomic-box-ref stop?)))))
              (:- (decode-telemetry-waves tel) :fixnum)))))
    (%maybe-rewind-spec-open-kv! prog bk pos0 (length toks-rev))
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
                         (else (%dfa-encode-text-cached rt "\"")))))
      (values (string-append "\"" safe "\"") npnd em-n wvs))))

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
          (if (dfa-open-span-wave-session-admissible? temp-milli (procedure? open-span-runner-opt) #t)
            (:- (open-span-runner-opt cur-tok (fxmax 1 (fxmin 16 max-toks)) on-tok! flush-wave! (lambda () (atomic-box-ref stop?)) warm-cont?) :fixnum)
            (let* ((snm (nd2-dfa-open-span-strategy-name (decode-backend-recurrent? bk) #f))
                   (eng (make-decode-engine (resolve-decode-strategy snm) bk))
                   (tel (decode-engine-run!
                          eng cur-tok (model-session-last-prompt-ids rt) (fxmax 1 (fxmin 16 max-toks)) temp seed
                          on-tok! flush-wave! #f (lambda () (atomic-box-ref stop?)))))
              (:- (decode-telemetry-waves tel) :fixnum)))))
    (%maybe-rewind-spec-open-kv! prog bk pos0 (length toks-rev))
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
  (let* ((stop? (make-atomic-box #f)) (toks-rev '()) (slice-str "") (em-n 0) (seen-any? #f)
         (pos0 (:- (gpu-prog-pos prog) :fixnum))
         (temp-milli (inexact->exact (round (fl* (flmax 0.0 temp) 1000.0))))
         (on-tok!
          (lambda (tid)
            (unless (atomic-box-ref stop?)
              (if (fx= tid eos)
                (atomic-box-try-set-once! stop? #t)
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
                       (when (and any? (fx> i start))
                         (let ((sl (substring frag start i)))
                           (emit-text-str! sl) (set! slice-str sl) (set! em-n (fx+ em-n 1))))
                       (atomic-box-try-set-once! stop? #t)))))))))
         (wvs
          (if (dfa-open-span-wave-session-admissible? temp-milli (procedure? open-span-runner-opt) #t)
            (:- (open-span-runner-opt cur-tok (fxmax 1 (fxmin 12 max-toks)) on-tok! flush-wave! (lambda () (atomic-box-ref stop?)) warm-cont?) :fixnum)
            (let* ((snm (nd2-dfa-open-span-strategy-name (decode-backend-recurrent? bk) #f))
                   (eng (make-decode-engine (resolve-decode-strategy snm) bk))
                   (tel (decode-engine-run!
                          eng cur-tok (model-session-last-prompt-ids rt) (fxmax 1 (fxmin 12 max-toks)) temp seed
                          on-tok! flush-wave! #f (lambda () (atomic-box-ref stop?)))))
              (:- (decode-telemetry-waves tel) :fixnum)))))
    (%maybe-rewind-spec-open-kv! prog bk pos0 (length toks-rev))
    (flush-wave!)
    (let* ((raw0 (string-append (:- (model-session-decode-tokens->string rt (reverse toks-rev)) :string) slice-str))
           ;; Trim leading whitespace so LALR lexeme advances cleanly on `identifier`
           (rn   (string-length raw0))
           (s0   (let lp ((i 0)) (if (and (fx< i rn) (char-whitespace? (string-ref raw0 i))) (lp (fx+ i 1)) i)))
           (raw  (substring raw0 s0 rn))
           (npnd (if (fx> (string-length slice-str) 0) (%dfa-encode-text-cached rt slice-str) '())))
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
                   (en-w? (%ident-char? (string-ref fl (fx- fn 1)) #f)))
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
         (bpe   (make-closure-bpe-codec-iface
                  (lambda (s) (model-session-encode-text rt s))
                  (lambda (ts) (model-session-decode-tokens->string rt ts)))))
    (let-values (((_iface raw) (make-lr-structural-oracle-iface snap bpe)))
        (let lp ((pending (list first-in-tok)) (emitted 0) (full-wvs 0)
                 (cum-risk 0) (min-wb 10000) (min-mb 10000) (esc? #f) (open-fidx 0) (last-word? #f))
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
                  (let* ((pend1 (if (fx> clen 0) (append pending (%dfa-encode-text-cached rt chain)) pending))
                         (exp   (grammar-snapshot-state-expectation snap (lr-structural-oracle-state raw)))
                         (raw-l (if (lr-state-expectation? exp) (lr-state-expectation-literals exp) '()))
                         (kinds (if (lr-state-expectation? exp) (lr-state-expectation-token-kinds exp) '()))
                         (lits  (if (and (null? kinds) (pair? raw-l) (pair? (cdr raw-l)))
                                  (%filter-stack-legal-lits raw raw-l)
                                  raw-l)))
                    (cond
                      ;; Stage B (`NVPR-T7/T8/T22` + `EC-3` + `SG-1`): Single-Pass Fused Forced-Prefix (`B <= 16`) + `mg_lmhead_shortlist`
                      ((and (null? kinds) (pair? lits)
                            (eq? (nvpr-dfa-state-collapse-action
                                   (length lits) +nvpr-max-shortlist-branch+
                                   (fxmin cum-risk max-risk) max-risk 0 #t)
                                 +nvpr-dfa-action-shortlist-collapse+))
                       (let* ((all-word? (and lw1?
                                              (let chk ((xs lits))
                                                (or (null? xs)
                                                    (let ((s (:- (car xs) :string)))
                                                      (and (fx> (string-length s) 0)
                                                           (%ident-char? (string-ref s 0) #t)
                                                           (chk (cdr xs))))))))
                              (pend-b    (if all-word? (append pend1 (%dfa-encode-text-cached rt " ")) pend1)))
                         (when all-word? (emit-text-str! " "))
                         (let-values (((ok-b? win-lit next-pend add-r b-wb b-mb _h)
                                       (%collapse-finite-literals! rt prog tenc b2 nops vocab eos sl-buf sl-cap pend-b first-in-tok lits)))
                           (if (or (not ok-b?) (not (lr-structural-oracle-advance-lexeme! raw win-lit)))
                             (%fail-vec t0)
                             (let* ((nxt-r (fx+ cum-risk add-r)) (over? (fx> nxt-r max-risk))
                                    (wn    (string-length win-lit))
                                    (lw2?  (and (fx> wn 0) (%ident-char? (string-ref win-lit (fx- wn 1)) #f))))
                               (when (and over? (not esc?))
                                 (atomic-fxbox-fetch-add! *dfa-fano-escapes* 1 (memory-order relaxed)))
                               (emit-text-str! win-lit)
                               (lp next-pend (fx+ em1 (fxmax 1 (fxquotient (fx+ wn 3) 4)))
                                   full-wvs nxt-r (fxmin min-wb b-wb) (fxmin min-mb b-mb) (or esc? over?) open-fidx lw2?))))))
                      ;; Stage C1: Open JSON/DSL String (`(str)`)
                      ((memq 'str kinds)
                       (emit-text-str! "\"")
                       (let ((cur-t (%flush-pending-to-cur-tok! rt (append pend1 (%dfa-encode-text-cached rt "\"")) first-in-tok))
                             (wc?   (structured-open-span-warm-continue? open-fidx)))
                         (let-values (((lex npnd on owvs)
                                       (%run-lr-open-str! rt prog bk eos cur-t (fx- max-toks em1)
                                                          temp seed emit-text-str! emit-token! flush-wave!
                                                          open-span-runner-opt wc?)))
                           (when (fx> on 0) (atomic-fxbox-fetch-add! *dfa-open-span-toks* on (memory-order relaxed)))
                           (if (lr-structural-oracle-advance-lexeme! raw lex)
                             (lp npnd (fx+ em1 on) (fx+ full-wvs owvs) cum-risk min-wb min-mb esc? (fx+ open-fidx 1) #f)
                             (%fail-vec t0)))))
                      ;; Stage C2: Open Number (`(number)` / `(num)`)
                      ((or (memq 'number kinds) (memq 'num kinds))
                       (let ((cur-t (%flush-pending-to-cur-tok! rt pend1 first-in-tok))
                             (wc?   (structured-open-span-warm-continue? open-fidx)))
                         (let-values (((lex npnd on owvs)
                                       (%run-lr-open-num! rt prog bk eos cur-t (fx- max-toks em1)
                                                          temp seed emit-text-str! emit-token! flush-wave!
                                                          open-span-runner-opt wc?)))
                           (when (fx> on 0) (atomic-fxbox-fetch-add! *dfa-open-span-toks* on (memory-order relaxed)))
                           (if (and (fx> (string-length lex) 0) (lr-structural-oracle-advance-lexeme! raw lex))
                             (lp npnd (fx+ em1 on) (fx+ full-wvs owvs) cum-risk min-wb min-mb esc? (fx+ open-fidx 1) #t)
                             (%fail-vec t0)))))
                      ;; Stage C3 (`SG-2`): Open Identifier (`(ident)` / `(identifier)`)
                      ((or (memq 'ident kinds) (memq 'identifier kinds))
                       (let* ((pend-id (if lw1?
                                         (begin (emit-text-str! " ")
                                                (append pend1 (%dfa-encode-text-cached rt " ")))
                                         pend1))
                              (cur-t   (%flush-pending-to-cur-tok! rt pend-id first-in-tok))
                              (wc?     (structured-open-span-warm-continue? open-fidx)))
                         (let-values (((lex npnd on owvs)
                                       (%run-lr-open-ident! rt prog bk eos cur-t (fx- max-toks em1)
                                                            temp seed emit-text-str! emit-token! flush-wave!
                                                            open-span-runner-opt wc?)))
                           (when (fx> on 0) (atomic-fxbox-fetch-add! *dfa-open-span-toks* on (memory-order relaxed)))
                           (if (and (fx> (string-length lex) 0) (lr-structural-oracle-advance-lexeme! raw lex))
                             (lp npnd (fx+ em1 on) (fx+ full-wvs owvs) cum-risk min-wb min-mb esc? (fx+ open-fidx 1) #t)
                             (%fail-vec t0)))))
                      ;; Fail closed on any unhandled LALR state (ZERO unconstrained fallback!)
                      (else
                       (atomic-fxbox-fetch-add! *dfa-faults* 1 (memory-order relaxed))
                       (%fail-vec t0))))))))))))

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
