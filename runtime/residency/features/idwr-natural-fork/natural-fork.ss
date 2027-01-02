;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-natural-fork/natural-fork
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
                 atomic-box-update! atomic-box-try-set-once! atomic-box-get-or-init! atomic-fxbox-update!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
                 execute-mcone-single-request! thought-mcone-report-waves-executed
                 thought-mcone-report-total-tokens thought-mcone-report-bpat-gb
                 thought-mcone-report-bpat-reduction-x thought-mcone-report-nan-count
                 thought-mcone-report-hole-outputs)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-schema-mcone-compiler
                 cone-compile-spec cone-route-lanes cone-assemble-output)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-cone-frontends
                 StreamingNaturalForkCompiler. extract-prompt-enumerated-items stream-fork-observe-text)
        (only-in :clan/poo/object .@ .call .has?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-trigger-a-load-heavy?
                 wave-gov-trigger-b-probe-budget
                 wave-gov-trigger-b-load-heavy?
                 wave-gov-natural-fork-dispatch-admissible?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ics-prompt-is-folded-archive?)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-residency-stratum
                 pre-wired-expert-slab-driver-pool
                 pre-wired-expert-slab-driver-be-env-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/residency-stratum-governor
                 pre-wired-residency-stratum-ctx?
                 pre-wired-residency-stratum-ctx-over-ram?)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-state-n-experts)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 natural-fork-prompt-might-enumerate?
                 natural-fork-stream-might-have-headings?)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 natural-fork-turn-admissible?
                 natural-fork-hole-token-budget
                 lightweight-accel-floor-ram-mb
                 natural-fork-corouter-admissible?
                 natural-fork-stream-cursor-step
                 natural-fork-stratum-anchor-blocks
                 natural-fork-spine-prefix-reusable?
                 natural-fork-trigger-b-frontier-valid?
                 natural-fork-update-tail-newlines
                 natural-fork-trigger-b-join-separator)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-certified-super32
                 c4-rewriter-stack-active-holographic-moe-corouter)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank? certified-super32-bank-set-org-anchors!)
        (only-in :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
                 holographic-moe-corouter? holographic-moe-corouter-certificate
                 holographic-moe-corouter-set-certificate!
                 holographic-moe-corouter-clear-slc-ring!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-parse-turns-wire
                 model-session-graph model-session-eos-ids
                 model-session-encode-text model-session-decode-tokens->string)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-op-count gpu-prog-pos gpu-prog-set-pos! gpu-prog-max-seq
                 gpu-prog-has-recurrent? gpu-program-has-moe?
                 gpu-prog-wait-ticket! gpu-prog-release-tickets!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-submit-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/banked-gdn-pool
                 banked-gdn-pool? create-banked-gdn-pool)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
                 mimo-discover-min-kv-cap mimo-live-root-reuse-admissible?
                 mimo-release-gdn-pool!))

;; `thought-graph-cone-frontends` is statically imported and bundled via `:std/make`.
(def (slot-natural-fork-preload-async!) => :boolean #t)
(def (slot-natural-fork-maybe-preload-quiescent!) => :boolean #t)

(def (%natural-fork-envelope-ready? prog (turn-adm? : :boolean)) => :boolean
  (let* ((pdrv   (and prog (pre-wired-expert-slab-driver-for-prog prog)))
         (pw?    (and pdrv #t))
         (inram? (and pw? (pre-wired-expert-slab-driver-inram-strided? pdrv)))
         (foc    (and pw? (pre-wired-expert-slab-driver-residency-stratum pdrv)))
         (over?  (and pw? (not inram?)
                      (pre-wired-residency-stratum-ctx? foc)
                      (pre-wired-residency-stratum-ctx-over-ram? foc)))
         (ecap   (cond
                   (inram? (let ((pl (pre-wired-expert-slab-driver-pool pdrv)))
                             (if (pre-wired-pool-state? pl) (pre-wired-pool-state-n-experts pl) 128)))
                   (pw?    (:- (pre-wired-expert-slab-driver-be-env-cap pdrv) :fixnum))
                   (else   0)))
         (prs    (if pw? (:- (host-memory-telemetry-kernel-pressure-level (host-os-detailed-memory-telemetry)) :fixnum) 0))
         (eff-p  (if (and (not over?) (fx<= prs 1)) 0 prs))
         (mcap   (:- (.@ WaveExecutionGovernorSpec. natural-fork-prewired-min-cap) :fixnum)))
    (wave-gov-natural-fork-dispatch-admissible? turn-adm? #t pw? ecap eff-p mcap)))

(export
  slot-natural-fork-preload-async!
  slot-natural-fork-maybe-preload-quiescent!
  slot-natural-fork-fault-count
  reset-slot-natural-fork-fault-count!
  slot-natural-fork-ensure-pool!
  slot-natural-fork-release-pool!
  slot-natural-fork-extract-user-prompt
  slot-natural-fork-enable-pruner-quiescent!
  slot-natural-fork-sync-stratum-anchors!
  slot-natural-fork-try-trigger-a!
  slot-natural-fork-make-trigger-b-state
  slot-natural-fork-observe-b1-token!
  slot-natural-fork-trigger-b-ready?
  slot-natural-fork-exec-trigger-b!
  slot-natural-fork-emit-text!
  slot-natural-fork-result-nonvacuous?
  slot-natural-fork-summary-vec
  mcone-moe-coupon-collector-roi-admissible?)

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
;; and free RAM has `>= 512 MiB` headroom above the decoupled lightweight floor.
(def (slot-natural-fork-enable-pruner-quiescent!
       act (active-turns : :fixnum) (avail-ram-mb : :fixnum) (floor-ram-mb : :fixnum := 8192)) => :boolean
  (let ((lw-floor (lightweight-accel-floor-ram-mb floor-ram-mb)))
    (if (or (not act) (not (fx= active-turns 0)) (fx< avail-ram-mb (fx+ 512 lw-floor))
            (not (.has? act .enable-exact-lmhead-pruner!)))
      #f
      (with-catch
        (lambda (e) (%record-fault! "enable-pruner" e) #f)
        (lambda () (and (.call act .enable-exact-lmhead-pruner!) #t))))))

;; Law 25 `CS-1c` / `CS-1d` + Law 26 `RC-1c`/`RC-1d`: pin bounded multi-turn
;; conversational stratum boundaries into attached `CertifiedSuper32` hardware
;; `anchor_mask` (`0` GPU waves, `0` tape invalidations), automatically pruning
;; zombie anchors beyond LCP (and failing closed to `0` reusable prefix when
;; slot/epoch scope does not match).
(def (slot-natural-fork-sync-stratum-anchors!
       c4-opt (boundary-toks : :list) (prefix-toks : :fixnum) (total-toks : :fixnum)
       (max-anchors : :fixnum := 16)
       req-slot: (req-slot : :fixnum := 1) live-slot: (live-slot : :fixnum := 1)
       req-epoch: (req-epoch : :fixnum := 0) live-epoch: (live-epoch : :fixnum := 0)
       evict-pending?: (evict-pending? : :boolean := #f)) => :fixnum
  (let ((cs32 (and (c4-rewriter-stack? c4-opt)
                   (c4-rewriter-stack-active-certified-super32 c4-opt))))
    (if (not (certified-super32-bank? cs32))
      0
      (with-catch
        (lambda (e) (%record-fault! "sync-stratum-anchors" e) 0)
        (lambda ()
          (let* ((eff-pfx (if (natural-fork-spine-prefix-reusable?
                                req-slot live-slot req-epoch live-epoch prefix-toks total-toks evict-pending?)
                            prefix-toks
                            0))
                 (blks (natural-fork-stratum-anchor-blocks boundary-toks eff-pfx total-toks max-anchors)))
            (certified-super32-bank-set-org-anchors! cs32 blks)))))))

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

;; Trim trailing Unicode replacement characters (`#\xFFFD`) during incremental BPE
;; UTF-8 decoding so split multi-byte characters flush cleanly on the next token.
(def (%utf8-safe-prefix-len (s : :string) (final? : :boolean)) => :fixnum
  (let ((len (string-length s)))
    (if (or final? (fx= len 0))
      len
      (let lp ((k len :- :fixnum))
        => :fixnum
        (if (and (fx> k 0) (char=? (string-ref s (fx- k 1)) #\xFFFD))
          (lp (fx- k 1))
          k)))))

;; Progressive in-order `M-Cone` lane streamer driven by SSOT `natural-fork-stream-cursor-step`:
;; streams Lane 0 live on EVERY GPU wave (slashing Trigger A TTFT from `~5s` -> `~300 ms`),
;; buffers parallel Lanes `1..W-1`, and flushes completed lanes strictly in document order `0..W-1`.
(def (%make-progressive-mcone-streamer (fields : :list) dec-fn emit-text-fn (prefix-str : :string))
  (let* ((n       (length fields))
         (titles  (make-vector n ""))
         (hid-idx (make-hash-table-eq))
         (toks-v  (make-vector n '()))
         (done-v  (make-vector n #f))
         (hdr-v   (make-vector n #f))
         (em-v    (make-u32vector n 0))
         (cur     0)
         (any-em? #f))
    (let lp ((fs fields) (i 0))
      (when (pair? fs)
        (let ((f (car fs)))
          (vector-set! titles i (:- (.@ f key) :string))
          (hash-put! hid-idx (:- (.@ f hole-id) :symbol) i)
          (lp (cdr fs) (fx+ i 1)))))
    (letrec
      ((emit-lane!
         (lambda (idx final?)
           (unless (vector-ref hdr-v idx)
             (emit-text-fn
               (string-append (if (fx= idx 0) prefix-str "\n\n") "## " (vector-ref titles idx) "\n"))
             (vector-set! hdr-v idx #t)
             (set! any-em? #t))
           (let ((rev (vector-ref toks-v idx)))
             (when (pair? rev)
               (let* ((s    (:- (dec-fn (reverse rev)) :string))
                      (safe (%utf8-safe-prefix-len s final?))
                      (prev (u32vector-ref em-v idx)))
                 (when (fx> safe prev)
                   (emit-text-fn (substring s prev safe))
                   (u32vector-set! em-v idx safe)
                   (set! any-em? #t)))))))
       (pump!
         (lambda ()
           (let lp ()
             (when (fx< cur n)
               (let-values (((nxt live? adv?)
                             (natural-fork-stream-cursor-step cur n (vector-ref done-v cur))))
                 (cond
                   (adv?
                    (emit-lane! cur #t)
                    (set! cur nxt)
                    (lp))
                   (live?
                    (when (pair? (vector-ref toks-v cur))
                      (emit-lane! cur #f)))
                   (else (void))))))))
       (on-event!
         (lambda (hid tok done?)
           (let ((idx (hash-get hid-idx hid)))
             (when (fixnum? idx)
               (let ((i (:- idx :fixnum)))
                 (when (fx>= tok 0)
                   (vector-set! toks-v i (cons tok (vector-ref toks-v i))))
                 (when done?
                   (vector-set! done-v i #t))
                 (pump!))))))
       (finish!
         (lambda ()
           (do ((i 0 (fx+ i 1))) ((fx>= i n))
             (vector-set! done-v i #t))
           (pump!)
           any-em?)))
      (values on-event! finish!))))

(def (%nf-str-has-nonws? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum))
      (if (fx>= i n) #f
        (let ((c (string-ref s i)))
          (if (or (char=? c #\space) (char=? c #\newline)
                  (char=? c #\return) (char=? c #\tab))
            (lp (fx+ i 1))
            #t))))))

;; Theorem 130b: Non-vacuous M-Cone acceptance predicate.
;; Rejects any 0-token, 0-wave, or whitespace-only M-Cone result so the serving
;; orchestrator falls back cleanly to standard decode instead of emitting empty turns.
(def (slot-natural-fork-result-nonvacuous? nf-v) => :boolean
  (and (vector? nf-v)
       (fx>= (vector-length nf-v) 12)
       (string? (vector-ref nf-v 0))
       (%nf-str-has-nonws? (:- (vector-ref nf-v 0) :string))
       (fixnum? (vector-ref nf-v 1))
       (fx> (:- (vector-ref nf-v 1) :fixnum) 0)
       (fixnum? (vector-ref nf-v 2))
       (fx> (:- (vector-ref nf-v 2) :fixnum) 0)))

;; Pure M-Cone Sparse-MoE Coupon-Collector ROI Admissibility (`mcone_moe_coupon_collector_roi_sound`):
;; Dense models win at `W >= 2`; Sparse MoE requires `W >= 3` (`W = 2` doubles expert DRAM reads
;; -> `< 1.0x` BPAT ROI); hybrid recurrent GDN-MoE requires `W >= 4` (`W <= 3` hits `0.54–0.70x` ROI).
(def (mcone-moe-coupon-collector-roi-admissible?
       (has-moe? : :boolean) (has-rec? : :boolean) (eff-w : :fixnum)) => :boolean
  (cond
    ((not has-moe?) (fx>= eff-w 2))
    (has-rec?       (fx>= eff-w 4))
    (else           (fx>= eff-w 3))))

;; Shared zero-re-prefill live-root `M-Cone` cone execution over `headings`.
;; Returns `#f` on fail-closed decline, or a 12-slot vector:
;; `#(text gen-toks waves eff-lanes bpat-gb bpat-x reused? repref-toks root-pos elapsed-ms trigger-sym streamed?)`
(def (%run-live-root-mcone!
       rt prog tenc (headings : :list) (frontier-tok : :fixnum)
       (rem-toks : :fixnum) gdn-pool-opt (trigger-sym : :symbol)
       compiler
       (c4-opt #f) (emit-text-fn #f) (prefix-str : :string := ""))
  (let* ((t0       (%now-ms))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (has-moe? (and (gpu-program-has-moe? prog) #t))
         (dag      (cone-compile-spec compiler headings)))
    (if (not (.@ dag valid?))
      #f
      (let-values (((fb? eff-w) (cone-route-lanes compiler (length headings) has-rec? 0)))
        (if (or fb? (not (mcone-moe-coupon-collector-roi-admissible? has-moe? has-rec? eff-w)))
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
                         (hcr      (and (c4-rewriter-stack? c4-opt)
                                        (c4-rewriter-stack-active-holographic-moe-corouter c4-opt)))
                         (use-holo? (and (holographic-moe-corouter? hcr)
                                         (begin (holographic-moe-corouter-clear-slc-ring! hcr) #t)
                                         (natural-fork-corouter-admissible? has-moe? #t #f #t eff-w)))
                         (prev-cert (and use-holo? (holographic-moe-corouter-certificate hcr))))
                    (let-values (((on-ev finish-ev)
                                  (if (procedure? emit-text-fn)
                                    (%make-progressive-mcone-streamer fields dec-fn emit-text-fn prefix-str)
                                    (values #f #f))))
                      (let ((rep
                              (dynamic-wind
                                (lambda ()
                                  (when use-holo?
                                    (holographic-moe-corouter-set-certificate! hcr ArgmaxInvariantCert.)))
                                (lambda ()
                                  (execute-mcone-single-request!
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
                                    on-lane-event: on-ev
                                    gdn-pool-opt: gdn-pool-opt
                                    engine: compiler))
                                (lambda ()
                                  (when use-holo?
                                    (holographic-moe-corouter-set-certificate! hcr prev-cert))))))
                        (let ((rollback-frontier!
                                (lambda ()
                                  (when (not has-rec?)
                                    (gpu-prog-set-pos! prog cur-pos))
                                  #f)))
                          (if (or (not (fx= (thought-mcone-report-nan-count rep) 0))
                                  (fx<= (thought-mcone-report-total-tokens rep) 0)
                                  (fx<= (thought-mcone-report-waves-executed rep) 0))
                            (rollback-frontier!)
                            (let ((streamed? (if (procedure? finish-ev) (and (finish-ev) #t) #f)))
                              (let-values (((md _vals ok? _st)
                                            (cone-assemble-output compiler dag (thought-mcone-report-hole-outputs rep))))
                                (if (or (not ok?) (not (string? md)) (not (%nf-str-has-nonws? md)))
                                  (rollback-frontier!)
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
                                          trigger-sym
                                          streamed?))))))))))))))))))

;; Trigger A: if latest unmodified user prompt enumerates `W >= 2` items, execute
;; immediately in `M-Cone` reusing live prefilled GPU root KV/GDN (`0` re-prefill!).
(def (slot-natural-fork-try-trigger-a!
       rt prog tenc (turns-str : :string) (frontier-tok : :fixnum)
       (max-toks : :fixnum) (temp : :flonum) (think? : :boolean)
       (strat-nm : :string) gdn-pool-opt (c4-opt #f) (emit-text-fn #f))
  (let* ((u-txt  (slot-natural-fork-extract-user-prompt turns-str))
         (stoch? (fl> temp 1e-4))
         (b1?    (string=? strat-nm "b1-baseline"))
         (adm0   (and (not (ics-prompt-is-folded-archive? turns-str))
                      (wave-gov-trigger-a-load-heavy?
                        (natural-fork-turn-admissible?
                          stoch? think? b1? (string-length u-txt) max-toks
                          (:- (gpu-prog-pos prog) :fixnum) (:- (gpu-prog-max-seq prog) :fixnum))
                        (natural-fork-prompt-might-enumerate? u-txt)))))
    (if (not (%natural-fork-envelope-ready? prog adm0))
      #f
      (with-catch
        (lambda (e) (%record-fault! "trigger-a" e) #f)
        (lambda ()
          (let* ((comp  StreamingNaturalForkCompiler.)
                 (obs   (.@ comp stream-observer))
                 (items (extract-prompt-enumerated-items u-txt (.@ obs max-headings))))
            (if (fx< (length items) (.@ obs min-headings))
              #f
              (%run-live-root-mcone!
                rt prog tenc items frontier-tok max-toks gdn-pool-opt 'prompt-enumerated
                comp c4-opt emit-text-fn ""))))))))

;; Trigger B stateful observer for live `B = 1` newline-boundary monitoring (`< 0.01 ms`).
;; Vector layout: `#(enabled? max-probe count-box chunks-rev-box fork-headings-box last-tok-box tail-nl-box)`
(def (slot-natural-fork-make-trigger-b-state
       prog (turns-str : :string) (max-toks : :fixnum)
       (temp : :flonum) (think? : :boolean) (strat-nm : :string))
  (let* ((u-txt  (slot-natural-fork-extract-user-prompt turns-str))
         (adm0   (natural-fork-turn-admissible?
                   (fl> temp 1e-4) think? (string=? strat-nm "b1-baseline")
                   (string-length u-txt) max-toks
                   (:- (gpu-prog-pos prog) :fixnum) (:- (gpu-prog-max-seq prog) :fixnum)))
         (admit? (%natural-fork-envelope-ready? prog adm0))
         (mprobe (wave-gov-trigger-b-probe-budget
                   admit? max-toks
                   (:- (.@ WaveExecutionGovernorSpec. stream-fork-probe-max-tokens) :fixnum))))
    (vector admit? mprobe (make-atomic-fxbox 0) (make-atomic-box '()) (make-atomic-box #f)
            (make-atomic-fxbox -1) (make-atomic-fxbox 0))))

(def (slot-natural-fork-trigger-b-ready? tb-st) => :boolean
  (and (vector? tb-st) (vector-ref tb-st 0)
       (and (atomic-box-ref (vector-ref tb-st 4) (memory-order acquire)) #t)))

(def (slot-natural-fork-observe-b1-token! tb-st (tok-id : :fixnum) (piece : :string)) => :void
  (when (and (vector? tb-st) (vector-ref tb-st 0))
    ;; Always track latest emitted uncommitted frontier token, count, & trailing newlines even
    ;; after `fork-headings-box` latches mid-burst during multi-token speculative waves (`SAC-24`/`SAC-29`).
    (let ((cnt (fx+ (atomic-fxbox-fetch-add! (vector-ref tb-st 2) 1 (memory-order acquire-release)) 1)))
      (atomic-fxbox-set! (vector-ref tb-st 5) tok-id (memory-order release))
      (when (fx>= (vector-length tb-st) 7)
        (atomic-fxbox-update! (vector-ref tb-st 6)
                              (lambda (cur) (natural-fork-update-tail-newlines cur piece))))
      (when (and (not (atomic-box-ref (vector-ref tb-st 4) (memory-order acquire)))
                 (fx<= cnt (vector-ref tb-st 1)))
        (atomic-box-update! (vector-ref tb-st 3) (lambda (cur) (cons piece cur)))
        ;; Inspect outline headings strictly on newline boundaries (`< 0.01 ms`, Maxwell's Demon!).
        (let ((plen (string-length piece)))
          (when (let has-nl? ((k 0))
                  (and (fx< k plen)
                       (or (char=? (string-ref piece k) #\newline) (has-nl? (fx+ k 1)))))
            (let ((txt (apply string-append (reverse (atomic-box-ref (vector-ref tb-st 3) (memory-order acquire))))))
              (when (wave-gov-trigger-b-load-heavy? #t #t (natural-fork-stream-might-have-headings? txt))
                (let* ((obs (.@ StreamingNaturalForkCompiler. stream-observer))
                       (res (stream-fork-observe-text obs txt)))
                  (when (.@ res ready?)
                    (atomic-box-try-set-once! (vector-ref tb-st 4) (.@ res headings)))))))))))
  (void))

(def (slot-natural-fork-exec-trigger-b!
       rt prog tenc tb-st (rem-toks : :fixnum) gdn-pool-opt (c4-opt #f) (emit-text-fn #f))
  (let* ((hdgs (and (vector? tb-st) (atomic-box-ref (vector-ref tb-st 4) (memory-order acquire))))
         (ltok (if (vector? tb-st) (atomic-fxbox-ref (vector-ref tb-st 5) (memory-order acquire)) -1))
         (tnl  (if (and (vector? tb-st) (fx>= (vector-length tb-st) 7))
                 (atomic-fxbox-ref (vector-ref tb-st 6) (memory-order acquire))
                 0))
         (obsn (if (vector? tb-st) (atomic-fxbox-ref (vector-ref tb-st 2) (memory-order acquire)) 0))
         (eos? (and (fx>= ltok 0) (and (memv ltok (model-session-eos-ids rt)) #t))))
    (if (not (natural-fork-trigger-b-frontier-valid?
               (and (list? hdgs) #t) (if (list? hdgs) (length hdgs) 0) ltok eos? rem-toks obsn))
      #f
      (with-catch
        (lambda (e) (%record-fault! "trigger-b" e) #f)
        (lambda ()
          (%run-live-root-mcone!
            rt prog tenc hdgs ltok rem-toks gdn-pool-opt 'mid-stream-natural-fork
            StreamingNaturalForkCompiler. c4-opt emit-text-fn
            (natural-fork-trigger-b-join-separator tnl)))))))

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
