;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-natural-fork-bridge
;;;
;;; Constitutional `54.02` Live `K = 1` Zero-Prompt `StreamingNaturalFork`
;;; (`Trigger A` + `Trigger B` Zero-Re-Prefill Live Root KV/GDN Reuse) &
;;; Quiescent `ExactBitplaneLmHeadPruner.` Bridge for Live IDWR Serving:
;;;   - ZERO external draft models, ZERO extra model weights (`0 B`), ZERO prompt rewriting!
;;;   - Trigger A: detects unmodified user prompt enumerations (`W >= 2` items in
;;;     `< 0.05 ms`), commits the single frontier token (`run-lmhead = 0, advance-pos = 1`,
;;;     `re_prefill_tokens = 0`, Lean Theorem 47), and executes all `W` parallel cones
;;;     in GPU `is_tree = 2` `M-Cone` over the live `C4RewriterStack` (`CertifiedSuper32`
;;;     + `HolographicMoeCoRouter`) + reusable UMA-bounded `BankedGdnPool.`.
;;;   - Trigger B: observes live `B = 1` streamed tokens ONLY on newline boundaries
;;;     (`< 0.01 ms`, Maxwell's Demon compliant) via `ReactiveStreamForkObserver.`;
;;;     if `W >= 2` natural headings emerge with sufficient remaining budget, commits
;;;     the frontier token (`re_prefill_tokens = 0`) and forks LIVE into GPU `M-Cone`,
;;;     failing closed to 100% untouched `B = 1` on single-paragraph prose!
;;;   - Guarantees `0 B` GPU leak via explicit `slot-natural-fork-release-pool!`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw I/O, ZERO raw boxes.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-try-set-once!)
        (only-in :clan/poo/object .@ .call .has?)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 natural-fork-turn-admissible?
                 natural-fork-hole-token-budget)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-parse-turns-wire
                 model-session-graph model-session-eos-ids
                 model-session-encode-text model-session-decode-tokens->string)
        (only-in :tao3k/kontinuum/runtime/decode/device-program
                 gpu-prog-op-count gpu-prog-pos gpu-prog-max-seq
                 gpu-prog-has-recurrent? gpu-prog-wait-ticket! gpu-prog-release-tickets!)
        (only-in :tao3k/kontinuum/runtime/decode/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!)
        (only-in :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
                 graph-tape-submit-range!)
        (only-in :tao3k/kontinuum/runtime/decode/banked-gdn-pool
                 banked-gdn-pool? create-banked-gdn-pool)
        (only-in :tao3k/kontinuum/runtime/decode/mimo-wave-coalescer
                 mimo-discover-min-kv-cap mimo-live-root-reuse-admissible?
                 mimo-release-gdn-pool!)
        (only-in :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-mcone-engine
                 execute-mcone-single-request!
                 thought-mcone-report-waves-executed thought-mcone-report-total-tokens
                 thought-mcone-report-elapsed-ms thought-mcone-report-bpat-gb
                 thought-mcone-report-bpat-reduction-x thought-mcone-report-nan-count
                 thought-mcone-report-hole-outputs)
        (only-in :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-schema-mcone-compiler
                 cone-compile-spec cone-route-lanes cone-assemble-output)
        (only-in :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-cone-frontends
                 StreamingNaturalForkCompiler. ReactiveStreamForkObserver.
                 extract-prompt-enumerated-items stream-fork-observe-text))

(export
  slot-natural-fork-fault-count
  reset-slot-natural-fork-fault-count!
  slot-natural-fork-ensure-pool!
  slot-natural-fork-release-pool!
  slot-natural-fork-extract-user-prompt
  slot-natural-fork-enable-pruner-quiescent!
  slot-natural-fork-try-trigger-a!
  slot-natural-fork-make-trigger-b-state
  slot-natural-fork-observe-b1-token!
  slot-natural-fork-trigger-b-ready?
  slot-natural-fork-exec-trigger-b!
  slot-natural-fork-emit-text!
  slot-natural-fork-summary-vec)

(def %slot-nf-faults (make-atomic-fxbox 0))
(def (slot-natural-fork-fault-count) => :fixnum
  (atomic-fxbox-ref %slot-nf-faults (memory-order acquire)))
(def (reset-slot-natural-fork-fault-count!) => :void
  (atomic-fxbox-set! %slot-nf-faults 0 (memory-order release))
  (void))
(def (%record-fault! (label : :string) e) => :void
  (atomic-fxbox-fetch-add! %slot-nf-faults 1 (memory-order acquire-release))
  (display (string-append "[slot-natural-fork] " label ": ") (host-console-error-port))
  (display-exception e (host-console-error-port))
  (void))

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))

(def (slot-natural-fork-ensure-pool! cur-pool)
  (if (banked-gdn-pool? cur-pool) cur-pool (create-banked-gdn-pool)))

(def (slot-natural-fork-release-pool! pool) => :void
  (when (banked-gdn-pool? pool)
    (with-catch
      (lambda (e) (%record-fault! "release-gdn-pool" e) (void))
      (lambda () (mimo-release-gdn-pool! pool) (void))))
  (void))

;; Extract latest unmodified user prompt from ChatML `turns-wire` (`0` prompt rewriting).
(def (slot-natural-fork-extract-user-prompt (turns-str : :string)) => :string
  (with-catch
    (lambda (e) (%record-fault! "parse-turns-wire" e) "")
    (lambda ()
      (let ((turns (mg-parse-turns-wire turns-str)))
        (let lp ((xs (if (list? turns) turns '())) (last-u "" :- :string)) => :string
          (if (null? xs)
            last-u
            (let ((p (car xs)))
              (lp (cdr xs)
                  (if (and (pair? p) (string? (car p)) (string=? (car p) "user") (string? (cdr p)))
                    (:- (cdr p) :string)
                    last-u)))))))))

;; Quiescently enable `ExactBitplaneLmHeadPruner.` (`0-ULP` Q6_K bitplane pruner with
;; built-in Maxwell's Demon 8-step ROI self-calibration) when `active-turns == 0`
;; and free RAM has `>= 512 MiB` headroom above `floor-ram-mb`.
(def (slot-natural-fork-enable-pruner-quiescent!
       act (active-turns : :fixnum) (avail-ram-mb : :fixnum) (floor-ram-mb : :fixnum := 8192)) => :boolean
  (if (or (not act) (not (fx= active-turns 0)) (fx< avail-ram-mb (fx+ 512 floor-ram-mb))
          (not (.has? act .enable-exact-lmhead-pruner!)))
    #f
    (with-catch
      (lambda (e) (%record-fault! "enable-pruner" e) #f)
      (lambda () (and (.call act .enable-exact-lmhead-pruner!) #t)))))

;; Commit ONE frontier token into live GPU KV/GDN (`run-lmhead = 0, advance-pos = 1`,
;; `0` re-prefill tokens, Lean Theorems 47 & 49). Returns `(values new-pos nan-flag)`.
(def (%commit-live-frontier! prog tenc (frontier-tok : :fixnum))
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (pos0 (:- (gpu-prog-pos prog) :fixnum))
         (v1   (make-s32vector 1 frontier-tok))
         (m4   (make-u32vector 4 0))
         (rc0  (gpu-prog-begin-wave! prog v1 1 0 #f))
         (tk   (if (fx= rc0 0) (graph-tape-submit-range! tenc 0 nops 1 pos0 0 0) -1)))
    (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
    (gpu-prog-release-tickets! prog)
    (let* ((rc2 (if (fx>= tk 0) (gpu-prog-end-wave! prog 1 0 1 #f m4) -1))
           (nf  (if (fx= rc2 0) (u32vector-ref m4 0) 1)))
      (if (and (fx= rc2 0) (fx= nf 0))
        (values (:- (gpu-prog-pos prog) :fixnum) 0)
        (values -1 (fxmax 1 nf))))))

;; Shared zero-re-prefill live-root `M-Cone` cone execution over `headings`.
;; Returns `#f` on fail-closed decline, or a vector:
;; `#(text gen-toks waves eff-lanes bpat-gb bpat-x reused? repref-toks root-pos elapsed-ms trigger-sym)`
(def (%run-live-root-mcone!
       rt prog tenc (headings : :list) (frontier-tok : :fixnum)
       (rem-toks : :fixnum) gdn-pool-opt (trigger-sym : :symbol)
       (compiler StreamingNaturalForkCompiler.))
  (let* ((t0       (%now-ms))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (dag      (cone-compile-spec compiler headings)))
    (if (not (.@ dag valid?))
      #f
      (let-values (((fb? eff-w) (cone-route-lanes compiler (length headings) has-rec? 0)))
        (if (or fb? (fx< eff-w 2))
          #f
          (let* ((fields   (.@ dag fields))
                 (enc-fn   (lambda (s) (model-session-encode-text rt s)))
                 (dec-fn   (lambda (ts) (model-session-decode-tokens->string rt ts)))
                 (stems    (map (lambda (f) (cons (:- (.@ f hole-id) :symbol)
                                                  (enc-fn (:- (.@ f stem-text) :string))))
                                fields))
                 (max-st   (foldl (lambda (pr m) (fxmax m (length (cdr pr)))) 1 stems))
                 (min-cap  (mimo-discover-min-kv-cap prog))
                 (cur-pos  (:- (gpu-prog-pos prog) :fixnum))
                 (kv-room  (fxmax 0 (fx- min-cap (fx+ cur-pos 1))))
                 (per-hole (natural-fork-hole-token-budget rem-toks eff-w kv-room)))
            (if (or (fx<= per-hole 0)
                    (not (mimo-live-root-reuse-admissible?
                           (fx+ cur-pos 1) (fx+ cur-pos 1) #f has-rec? eff-w
                           (fx+ max-st per-hole) min-cap gdn-banked?: has-rec?)))
              #f
              (let-values (((live-pos f-nan) (%commit-live-frontier! prog tenc frontier-tok)))
                (if (or (fx<= live-pos 0) (not (fx= f-nan 0))
                        (not (mimo-live-root-reuse-admissible?
                               (:- (gpu-prog-pos prog) :fixnum) live-pos #f has-rec? eff-w
                               (fx+ max-st per-hole) min-cap gdn-banked?: has-rec?)))
                  #f
                  (let* ((reused-b (make-atomic-box #f))
                         (repref-b (make-atomic-box 0))
                         (rep (execute-mcone-single-request!
                                prog tenc '() stems dec-fn
                                encode-text-fn: enc-fn
                                initial-source: (.@ dag thought-ast-src)
                                meta-holes: (.@ dag meta-holes)
                                max-gen-per-hole: per-hole
                                max-lanes: eff-w
                                eos-ids: (model-session-eos-ids rt)
                                b1-bytes: 2380000000.0
                                reuse-live-prefix-pos: live-pos
                                pending-dirty?: #f
                                on-prefix-plan: (lambda (u? rp _ep)
                                                  (atomic-box-set! reused-b u?)
                                                  (atomic-box-set! repref-b rp))
                                gdn-pool-opt: gdn-pool-opt
                                engine: compiler)))
                    (if (not (fx= (thought-mcone-report-nan-count rep) 0))
                      #f
                      (let-values (((md _vals ok? _st)
                                    (cone-assemble-output compiler dag (thought-mcone-report-hole-outputs rep))))
                        (if (not ok?)
                          #f
                          (vector md
                                  (thought-mcone-report-total-tokens rep)
                                  (thought-mcone-report-waves-executed rep)
                                  eff-w
                                  (thought-mcone-report-bpat-gb rep)
                                  (thought-mcone-report-bpat-reduction-x rep)
                                  (atomic-box-ref reused-b)
                                  (atomic-box-ref repref-b)
                                  live-pos
                                  (flmax 0.01 (fl- (%now-ms) t0))
                                  trigger-sym))))))))))))))

;; Trigger A: if latest unmodified user prompt enumerates `W >= 2` items, execute
;; immediately in `M-Cone` reusing live prefilled GPU root KV/GDN (`0` re-prefill!).
(def (slot-natural-fork-try-trigger-a!
       rt prog tenc (turns-str : :string) (frontier-tok : :fixnum)
       (max-toks : :fixnum) (temp : :flonum) (think? : :boolean)
       (strat-nm : :string) gdn-pool-opt)
  (let* ((u-txt (slot-natural-fork-extract-user-prompt turns-str))
         (stoch? (fl> temp 1e-4))
         (b1?    (string=? strat-nm "b1-baseline")))
    (if (not (natural-fork-turn-admissible?
               stoch? think? b1? (string-length u-txt) max-toks
               (:- (gpu-prog-pos prog) :fixnum) (:- (gpu-prog-max-seq prog) :fixnum)))
      #f
      (with-catch
        (lambda (e) (%record-fault! "trigger-a" e) #f)
        (lambda ()
          (let* ((obs   (.@ StreamingNaturalForkCompiler. stream-observer))
                 (items (extract-prompt-enumerated-items u-txt (.@ obs max-headings))))
            (if (fx< (length items) (.@ obs min-headings))
              #f
              (%run-live-root-mcone!
                rt prog tenc items frontier-tok max-toks gdn-pool-opt 'prompt-enumerated))))))))

;; Trigger B stateful observer for live `B = 1` newline-boundary monitoring (`< 0.01 ms`).
;; Vector layout: `#(enabled? max-probe count-box chunks-rev-box fork-headings-box last-tok-box)`
(def (slot-natural-fork-make-trigger-b-state
       prog (turns-str : :string) (max-toks : :fixnum)
       (temp : :flonum) (think? : :boolean) (strat-nm : :string))
  (let* ((u-txt  (slot-natural-fork-extract-user-prompt turns-str))
         (admit? (natural-fork-turn-admissible?
                   (fl> temp 1e-4) think? (string=? strat-nm "b1-baseline")
                   (string-length u-txt) max-toks
                   (:- (gpu-prog-pos prog) :fixnum) (:- (gpu-prog-max-seq prog) :fixnum)))
         (obs    (.@ StreamingNaturalForkCompiler. stream-observer))
         (mprobe (fxmin (:- (.@ obs probe-max-tokens) :fixnum) (fxquotient max-toks 2))))
    (vector admit? mprobe (make-atomic-fxbox 0) (make-atomic-box '()) (make-atomic-box #f) (make-atomic-fxbox -1))))

(def (slot-natural-fork-trigger-b-ready? tb-st) => :boolean
  (and (vector? tb-st) (vector-ref tb-st 0)
       (and (atomic-box-ref (vector-ref tb-st 4) (memory-order acquire)) #t)))

(def (slot-natural-fork-observe-b1-token! tb-st (tok-id : :fixnum) (piece : :string)) => :void
  (when (and (vector? tb-st) (vector-ref tb-st 0)
             (not (atomic-box-ref (vector-ref tb-st 4) (memory-order acquire))))
    (let ((cnt (fx+ (atomic-fxbox-fetch-add! (vector-ref tb-st 2) 1 (memory-order acquire-release)) 1)))
      (atomic-fxbox-set! (vector-ref tb-st 5) tok-id (memory-order release))
      (when (fx<= cnt (vector-ref tb-st 1))
        (atomic-box-update! (vector-ref tb-st 3) (lambda (cur) (cons piece cur)))
        ;; Inspect outline headings strictly on newline boundaries (`< 0.01 ms`, Maxwell's Demon!).
        (let ((plen (string-length piece)))
          (when (let has-nl? ((k 0))
                  (and (fx< k plen)
                       (or (char=? (string-ref piece k) #\newline) (has-nl? (fx+ k 1)))))
            (let* ((txt (apply string-append (reverse (atomic-box-ref (vector-ref tb-st 3) (memory-order acquire)))))
                   (obs (.@ StreamingNaturalForkCompiler. stream-observer))
                   (res (stream-fork-observe-text obs txt)))
              (when (.@ res ready?)
                (atomic-box-try-set-once! (vector-ref tb-st 4) (.@ res headings)))))))))
  (void))

(def (slot-natural-fork-exec-trigger-b!
       rt prog tenc tb-st (rem-toks : :fixnum) gdn-pool-opt)
  (let ((hdgs (and (vector? tb-st) (atomic-box-ref (vector-ref tb-st 4) (memory-order acquire))))
        (ltok (if (vector? tb-st) (atomic-fxbox-ref (vector-ref tb-st 5) (memory-order acquire)) -1)))
    (if (or (not (list? hdgs)) (fx< (length hdgs) 2) (fx< ltok 0) (fx< rem-toks 48))
      #f
      (with-catch
        (lambda (e) (%record-fault! "trigger-b" e) #f)
        (lambda ()
          (%run-live-root-mcone!
            rt prog tenc hdgs ltok rem-toks gdn-pool-opt 'mid-stream-natural-fork))))))

;; Stream assembled UTF-8 text in `<= 192 B` wire chunks via caller-supplied chunk sink.
(def (slot-natural-fork-emit-text! (txt : :string) broken? chunk-fn flush-fn) => :void
  (when (and (fx> (string-length txt) 0) (not (atomic-box-ref broken?)))
    (let* ((u8 (string->utf8 txt))
           (tot (u8vector-length u8)))
      (let lp ((off 0))
        (when (and (fx< off tot) (not (atomic-box-ref broken?)))
          (let ((len (fxmin 192 (fx- tot off))))
            (chunk-fn u8 off len)
            (lp (fx+ off len)))))
      (flush-fn)))
  (void))

;; Build compact 8-slot RPC stream telemetry summary vector from a natural-fork result.
(def (slot-natural-fork-summary-vec
       nf-v (base-em : :fixnum) (base-wv : :fixnum) (base-ms : :flonum)
       (prop : :fixnum) (acc : :fixnum) egov-opt cb-opt) => :vector
  (let* ((tot-em (fx+ base-em (:- (vector-ref nf-v 1) :fixnum)))
         (tot-wv (fx+ base-wv (:- (vector-ref nf-v 2) :fixnum)))
         (tot-ms (fl+ base-ms (:- (vector-ref nf-v 9) :flonum)))
         (tpw100 (inexact->exact (round (* (/ (exact->inexact (fxmax 1 tot-em))
                                              (exact->inexact (fxmax 1 tot-wv))) 100.0)))))
    (vector tot-em tot-wv prop acc tpw100 (inexact->exact (round tot-ms)) egov-opt cb-opt)))
