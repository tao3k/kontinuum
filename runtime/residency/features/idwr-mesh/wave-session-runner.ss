;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/sync/concurrent
        (only-in :std/string/utf8 utf8->string)
        (only-in :clan/poo/object .@ .call object?)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/cjk/objects cjk-utf8-token-flags)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 model-profile-cjk-stability-enabled?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-state-cap-per-layer)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-coal-ready?
                 pre-wired-expert-slab-driver-surge-coal-ready?
                 pre-wired-expert-slab-driver-surge-dflash-fastpath?
                 pre-wired-expert-slab-driver-caller-floor-rank
                 pre-wired-expert-slab-driver-set-certificate!
                 pre-wired-expert-slab-driver-dense-bytes
                 pre-wired-expert-slab-driver-layers
                 pre-wired-expert-slab-driver-pool
                 pre-wired-slab-layer-H
                 pre-wired-slab-layer-n-experts
                 pre-wired-slab-layer-top-k
                 pre-wired-slab-layer-gu-stride
                 pre-wired-slab-layer-up-stride
                 pre-wired-slab-layer-dn-stride)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/control-plane-safety-policy
                 runner-asym-bkl-attach-admissible?)
        (only-in "./runtime-module-graph.ss"
                 active-idwr-bpat-wave-solver
                 adaptive-os-floor-mib)
        (only-in "./turn-stability-stepper.ss"
                 build-turn-stability-dispatch
                 full-rt-step-decode-wave-stability!)
        (only-in "./actor-wave-pipeline-runner.ss"
                 make-actor-wave-pipeline-env
                 actor-wave-pipeline-runtime-enabled?
                 run-three-stage-actor-wave-pipeline!)
        "./dflash-session-lifecycle.ss"
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-decode-piece-into-u8!)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-encode-text model-session-decode-tokens->string model-session-last-prompt-ids model-session-eos-ids
                 model-session-mtp-draft-fn model-session-mtp-advance! model-session-mtp-prefill-chunk! model-session-mtp-sync-b1-pre!
                 model-session-mtp-rewind!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq gpu-prog-set-pos! gpu-prog-has-recurrent?
                 gpu-program-recur-inputs-saved? gpu-program-recur-wave-B)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-recur-snapshot! gpu-prog-recur-restore! gpu-prog-recur-restore-and-replay!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
                 make-closure-open-span-runner-iface)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 open-span-wave-runner-admissible?
                 recurrent-open-span-rewind-action)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-super32-bank
                 c4-rewriter-stack-active-certified-super32
                 c4-rewriter-stack-active-holographic-moe-corouter
                 c4-rewriter-stack-active-logit-entropy-sensor)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor? logit-entropy-sensor-stats
                 logit-entropy-sensor-poll-wave! logit-entropy-sensor-poll-accepted!)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-sync
                 create-entropy-certificate-bridge
                 entropy-certificate-bridge? entropy-certificate-bridge-observe-wave!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 BoundedKlCert. ZeroUlpExactCert.)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-governor-observe-silicon-entropy!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/adaptive-waterfill-q2-policy
                 aqs-pruner-entropy-feed-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/entropy-backoff-sanctity-policy
                 ebc-dual-sensor-poll-source)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
                 silicon-entropy-sanitize-mbits)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-serve-dynamical-stability-desc
                 active-serve-dynamical-stability-enabled?
                 active-serve-dynamical-stability-enabled-for-profile?)
        (only-in :tao3k/kontinuum/runtime/config/features/policy-envelope/objects
                 make-policy-field-spec
                 create-policy-envelope-cell
                 policy-envelope-lookup
                 policy-envelope-register!)
        (only-in :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/policy-spec
                 CausalAntiCollapseSealedCore.
                 +causal-sealed-json-keys+)
        (only-in :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
                 super32-layer-bank super32-layer-bank?
                 super32-layer-bank-has-admissible-layer?
                 super32-layer-bank-prepare-wave!)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
                 epistemic-session-mtp-roi-admissible?)
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit?)
        (only-in :tao3k/kontinuum/runtime/edvm/objects
                 default-beyond-transformer-policy
                 create-beyond-transformer-policy
                 create-beyond-transformer-session
                 beyond-transformer-observe-piece!
                 beyond-transformer-session-exit-think!
                 beyond-transformer-session-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-set-bt-mcde-active!)
        "./full-rt-feature-assembly.ss"
        (only-in "./worker-acceleration-telemetry.ss"
                 worker-set-live-causal-stats!
                 worker-set-live-bpat-stats!
                 worker-set-live-beyond-transformer-stats!)
        "./wave-session-core.ss")

(export
  full-rt-wave-session-ensure!
  full-rt-wave-session-preseed-async!
  full-rt-wave-session-prestage-dflash-shortlist-async!
  full-rt-wave-session-ensure-dflash!
  full-rt-wave-session-dflash-post-chunk-hook
  full-rt-wave-session-dflash-post-chunk-window
  full-rt-wave-session-sync-dflash-prefill!
  full-rt-wave-session-sync-dflash-forced-span!
  full-rt-wave-session-sync-mtp-forced-span-pre!
  full-rt-wave-session-sync-mtp-forced-span-post!
  full-rt-wave-session-release!
  full-rt-wave-session-stats
  full-rt-wave-session-dflash-stats
  full-rt-wave-session-dflash-active?
  full-rt-wave-session-warm-prime-dflash!
  full-rt-wave-session-reset-dflash!
  full-rt-wave-session-rollback-dflash!
  full-rt-wave-session-reset-dflash-telemetry!
  full-rt-wave-session-entropy-gov
  full-rt-wave-session-stability-stats
  full-rt-make-abliterated-loop-stopper
  full-rt-wave-session-make-open-span-runner
  full-rt-wave-session-run-stream!)

(declare (block) (standard-bindings) (extended-bindings))

;; matching `full-rt-rpc.ss`'s telemetry contract.
(def (full-rt-wave-session-run-stream!
       prog tenc tjb-opt
       (eos-ids : :list)
       (first-in-tok : :fixnum)
       (hist-ids : :list)
       (max-tokens : :fixnum)
       (emit-token! : :procedure)
       (flush-wave! : :procedure)
       (stop-check-fn : :procedure)
       (broken-fn : :procedure)
       (rt-opt #f)
       (c4-opt #f)
       (tg-opt #f)
       (em-st-opt #f)
       (dflash-path-opt #f)
       (stab-br-opt #f)
       (profile-id-opt #f)
       (cb-opt #f)
       (on-think-close!-opt #f)
       (exact-lossless? #f))
  (let* ((jl    (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (ws    (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids rt-opt))
         (df    (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt rt-opt profile-id-opt ws c4-opt: c4-opt))
         (egov  ((.@ jl pb-entropy-gov) ws))
         (sens  (and (c4-rewriter-stack? c4-opt)
                     (c4-rewriter-stack-active-logit-entropy-sensor c4-opt)))
         (df-ok0? (and ((.@ jl dflash-engine?) df) #t))
         (pdrv0 (and prog (pre-wired-expert-slab-driver-for-prog prog)))
         (topo0? (and pdrv0
                      (or (and (pre-wired-expert-slab-driver-inram-strided? pdrv0)
                               (pre-wired-expert-slab-driver-coal-ready? pdrv0))
                          (and (pre-wired-expert-slab-driver-surge-dflash-fastpath? pdrv0)
                               (pre-wired-expert-slab-driver-surge-coal-ready? pdrv0)))
                      #t))
         (asym0? (runner-asym-bkl-attach-admissible?
                   (and cb-opt #t) (and exact-lossless? #t) (and pdrv0 #t) df-ok0? topo0?
                   (if pdrv0 (pre-wired-expert-slab-driver-caller-floor-rank pdrv0) 2)))
         (_asym-sync (when asym0?
                       (pre-wired-expert-slab-driver-set-certificate! pdrv0 BoundedKlCert.)))
         (cb    (cond
                  ((entropy-certificate-bridge? cb-opt) cb-opt)
                  ((and asym0? (logit-entropy-sensor? sens))
                   (create-entropy-certificate-bridge
                     caller-floor: BoundedKlCert.
                     span-guard-cert: ZeroUlpExactCert.
                     initial-protected-span?: #f
                     asym-root-exact?: #t
                     cs32-opt: (and (c4-rewriter-stack? c4-opt) (c4-rewriter-stack-active-certified-super32 c4-opt))
                     holo-opt: (and (c4-rewriter-stack? c4-opt) (c4-rewriter-stack-active-holographic-moe-corouter c4-opt))
                     tenc-opt: tenc
                     slab-drv-opt: pdrv0
                     entropy-slab-drv-opt: pdrv0))
                  (else #f)))
         (ds    (.@ FullRtWorkerFeatures. dynamical-stability))
         (cjkf  (.@ FullRtWorkerFeatures. cjk-stability))
         (cac   (.@ FullRtWorkerFeatures. causal-anti-collapse))
         (stab  (%full-rt-ensure-stability-bridge! prog stab-br-opt profile-id-opt))
         (stab-disp (and stab (build-turn-stability-dispatch jl ds cjkf cac)))
         (cobs  (and stab (%full-rt-make-cjk-stability-observer rt-opt profile-id-opt)))
         (hring (and stab (%full-rt-ensure-horizon-ring! prog)))
         (step! (.@ jl pb-step!))
         (seed! (.@ jl pb-seed-tokens!))
         (beg!  (.@ jl pb-begin-turn!))
         (fls!  (.@ jl pb-flush!))
         (df-ok? (and ((.@ jl dflash-engine?) df) #t))
         (df-eblk-fn (.@ jl dflash-entropy-blocked))
         (poll-rows-fn (.@ jl greedy-sensor-poll-rows))
         (pb-prn-nonce (.@ jl pb-pruner-wave-nonce))
         (pb-poll-prn! (.@ jl pb-poll-pruner-margin!))
         (last-prn-nonce (pb-prn-nonce ws))
         (pb-set-post-close! (.@ jl pb-set-post-close-ban-toks!))
         (pb-set-eos-redir!  (.@ jl pb-set-in-think-eos-redirect!))
         (ds-adv-egress!     (and stab (.@ ds advance-egress!)))
         (cac-obs-tok!       (and stab (.@ cac observe-token!)))
         (cac-obs-piece!     (and stab (.@ cac observe-piece!)))
         (cac-on-exit!       (and stab (.@ cac on-phase-exit!)))
         (cjk-reset!         (and stab (.@ cjkf reset-observer!)))
         (s32b  (and (c4-rewriter-stack? c4-opt)
                     (let ((b (c4-rewriter-stack-super32-bank c4-opt)))
                       (and (super32-layer-bank? b) b))))
         (close-think-tok
                (if tg-opt
                  (let ((tk ((.@ (.@ FullRtWorkerFeatures. think-oopp) core-close-tok) tg-opt)))
                    (if (fx>= tk 0) tk
                      (let ((ct ((.@ (.@ FullRtWorkerFeatures. think-oopp) close-toks) tg-opt)))
                        (if (and (pair? ct) (fixnum? (car ct))) (:- (car ct) :fixnum) -1))))
                  -1))
         (in-think? (and (fx>= close-think-tok 0)
                         (if tg-opt ((.@ (.@ FullRtWorkerFeatures. think-oopp) in-think-phase?) tg-opt) #t)))
         ;; Single-authority thinking-budget governance: when caller requests `'exact-lossless`
         ;; or `tg-opt` (`ect-stream-guard`) owns bounded thinking closure with 0-wave lag,
         ;; bypass `BeyondTransformer`'s async-lagged heuristic fold via `'exact-lossless`.
         (bt-pol  (if (or exact-lossless? (and tg-opt in-think?))
                    (create-beyond-transformer-policy mode: 'exact-lossless)
                    default-beyond-transformer-policy))
         (bt-sess (create-beyond-transformer-session in-think? (not in-think?) policy: bt-pol))
         (_rst-mcde (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
                      (when (pre-wired-expert-slab-driver? pdrv)
                        (pre-wired-expert-slab-driver-set-bt-mcde-active! pdrv #f))))
         (cgov  (and stab ((.@ cac create-session) in-think?)))
         (bf    (.@ FullRtWorkerFeatures. bpat-wave-solver))
         (bf-enter!          (.@ bf enter-wave!))
         (bf-leave!          (.@ bf leave-wave!))
         (bf-rec-tel!        (.@ bf record-telemetry!))
         (bslv  (%full-rt-ensure-bpat-solver! prog))
         (uma-geom (and bslv (%full-rt-capture-host-uma-geom)))
         (sir   (.@ FullRtWorkerFeatures. structured-ir-core))
         (ast-d (full-rt-wave-session-ensure-streaming-ast! prog hist-ids))
         (_seed-ast (when (pair? hist-ids) ((.@ sir streaming-ast-seed-prompt!) ast-d hist-ids 256)))
         (ast-obs! (.@ sir streaming-ast-observe-token!))
         (kv-obs!  (.@ sir kv-observe-turn!))
         (kv-plen  (.@ sir kv-shared-prefix-len))
         (kv-snap  (and rt-opt (pair? hist-ids) ((.@ sir kv-lookup-for-prompt) hist-ids)))
         (ans-out  (open-output-string))
         (ans-chars-box (box 0))
         (finish-kv-observe!
           (lambda ()
             (when (and rt-opt (pair? hist-ids) (not (broken-fn)) (fx>= (unbox ans-chars-box) 8))
               (let ((dec-fn (lambda (ts)
                               (with-catch (lambda (_e) "")
                                 (lambda () (:- (model-session-decode-tokens->string rt-opt ts) :string))))))
                 (let-values (((ok? pkey _snap) (kv-obs! hist-ids (get-output-string ans-out) #f #f dec-fn)))
                   (when ok?
                     (let ((ep (current-error-port)))
                       (display (string-append "[kv-synth] synthesized soft-shadow POO grammar key=" (if (string? pkey) pkey "?") "\n") ep)
                       (force-output ep))))))))
         (_reg-pe0 (when cgov (%ensure-causal-policy-envelope-registered!)))
         (tok-piece-fn (and cgov (%make-rt-tok-piece-str-fn rt-opt)))
         (pc-bans   (if tg-opt ((.@ (.@ FullRtWorkerFeatures. think-oopp) post-close-ban-toks) tg-opt) '()))
         (forced-closed?    #f)
         (ans-emitted       0)
         (ans-nonws-emitted 0)
         (esc-used  0)
         (acc   (make-s32vector 64 0))
         (t0    (%now-ms))
         (b1-cnt 0) (b1-ms 0.0) (eb-cnt 0) (eb-ms 0.0) (sp-cnt 0) (sp-ms 0.0) (sp-regs '())
         (stab-ms 0.0) (emit-ms 0.0) (poll-ms-box (box 0.0))
         (wave-entropy-polled-box (box #f))
         (postwave-poll-req? (.@ jl postwave-entropy-poll-required?))
         ;; `EBC-2a`: Check pruner fresh monotonic wave nonce FIRST (`src == 2`) so
         ;; intentional `ExactBitplaneLmHeadPruner` waves never falsely pollute
         ;; `LogitEntropySensor.` `stale-skips` while keeping op-20 waves (`src == 1`) fail-closed.
         (poll-silicon-entropy!
           (lambda ((rows-n : :fixnum) (acc-nodes #f))
             (set-box! wave-entropy-polled-box #t)
             (let ((tp0 (%now-ms)))
               (when (and (or (logit-entropy-sensor? sens) cb egov) (or cb egov))
                 (let* ((cur-pn (pb-prn-nonce ws))
                        (src    (ebc-dual-sensor-poll-source
                                  (logit-entropy-sensor? sens) (fx> cur-pn 0) cur-pn last-prn-nonce)))
                   (cond
                     ((fx= src 2)
                      (let-values (((pf? ph pm pnonce) (pb-poll-prn! ws last-prn-nonce)))
                        (when pf? (set! last-prn-nonce pnonce))
                        (if (aqs-pruner-entropy-feed-admissible? (logit-entropy-sensor? sens) pf?)
                          (let ((hm (silicon-entropy-sanitize-mbits (flfinite? ph) (inexact->exact (round (fl* ph 1000.0)))))
                                (mg (if (and (flfinite? pm) (fl>= pm 0.0)) (inexact->exact (round (fl* pm 1000.0))) 0)))
                            (when egov (entropy-governor-observe-silicon-entropy! egov ph))
                            (when cb (entropy-certificate-bridge-observe-wave! cb #t hm mg)))
                          (when (and (logit-entropy-sensor? sens) cb)
                            (entropy-certificate-bridge-observe-wave! cb #f 0 0)))))
                     ((fx= src 1)
                      (let-values (((fresh? _mx sh mm)
                                    (if (s32vector? acc-nodes)
                                      (logit-entropy-sensor-poll-accepted! sens acc-nodes rows-n)
                                      (logit-entropy-sensor-poll-wave! sens rows-n))))
                        (if fresh?
                          (let ((hm (silicon-entropy-sanitize-mbits (flfinite? sh) (inexact->exact (round (fl* sh 1000.0)))))
                                (mg (if (and (flfinite? mm) (fl>= mm 0.0)) (inexact->exact (round (fl* mm 1000.0))) 0)))
                            (when egov (entropy-governor-observe-silicon-entropy! egov sh))
                            (when cb (entropy-certificate-bridge-observe-wave! cb #t hm mg)))
                          (when cb
                            (entropy-certificate-bridge-observe-wave! cb #f 0 0))))))))
               (set-box! poll-ms-box (fl+ (:- (unbox poll-ms-box) :flonum) (flmax 0.0 (fl- (%now-ms) tp0)))))))
         (log-decode-timing!
           (lambda (em wv)
             (let* ((tot (flmax 0.01 (fl- (%now-ms) t0)))
                    (ep  (current-error-port))
                    (dfs (and df-ok? ((.@ jl dflash-stats) df)))
                    (dfg (lambda (k d) (let ((p (and (list? dfs) (assq k dfs)))) (if p (cdr p) d)))))
               (display
                 (string-append
                   "[decode-timing] em=" (number->string em)
                   " waves=" (number->string wv)
                   " tot=" (number->string (inexact->exact (round tot))) "ms"
                   " b1=" (number->string b1-cnt) "/" (number->string (inexact->exact (round b1-ms))) "ms"
                   " eblk=" (number->string eb-cnt) "/" (number->string (inexact->exact (round eb-ms))) "ms"
                   " spec=" (number->string sp-cnt) "/" (number->string (inexact->exact (round sp-ms))) "ms"
                   (if (pair? sp-regs)
                     (string-append " sp_regs=" (let lp-r ((xs (reverse sp-regs)) (acc ""))
                                                  (if (null? xs) acc
                                                    (lp-r (cdr xs)
                                                          (string-append acc (if (fx> (string-length acc) 0) "," "")
                                                                         (symbol->string (car xs)))))))
                     "")
                   " pipe=inline"
                   " stab=" (number->string (inexact->exact (round stab-ms))) "ms"
                   " emit=" (number->string (inexact->exact (round emit-ms))) "ms"
                   " poll=" (number->string (inexact->exact (round (:- (unbox poll-ms-box) :flonum)))) "ms"
                   (if (list? dfs)
                     (string-append
                       " df_roi_skip=" (number->string (dfg 'roi-skips 0))
                       " df_pf=" (number->string (dfg 'prefetch-hits 0)) "/" (number->string (dfg 'prefetch-discards 0))
                       " df_cal=" (number->string (dfg 'diff-cal-q16 0)))
                     "")
                   "\n")
                 ep)
               (force-output ep)))))
    ((.@ jl pb-set-escape-directive!) ws '() 0 -1 14.0)
    ((.@ jl pb-set-post-close-ban-toks!) ws (if in-think? '() pc-bans))
    ((.@ jl pb-set-eos-exclude-toks!) ws eos-ids)
    ((.@ jl pb-set-in-think-eos-redirect!) ws (if in-think? close-think-tok -1))
    ((.@ jl pb-attach-streaming-ast!) ws ast-d)
    ;; `SG-5`: Attach ROI-synthesized KV-cache POO grammar strictly in `0-ULP`
    ;; soft-shadow mode (`hard-r1? = #f`) when this KV prefix has repeated JSON shape.
    (if kv-snap
      (let ((bpe ((.@ sir make-bpe-codec)
                  (lambda (s) (model-session-encode-text rt-opt s))
                  (lambda (ts) (model-session-decode-tokens->string rt-opt ts)))))
        (let-values (((g-if g-raw) ((.@ sir make-lr-oracle) kv-snap bpe)))
          ((.@ jl pb-attach-grammar!) ws g-if #f g-raw)
          (let ((ep (current-error-port)))
            (display "[kv-synth] attached soft-shadow POO grammar (hard-r1=#f, 0-ULP)\n" ep)
            (force-output ep))))
      ((.@ jl pb-attach-grammar!) ws #f #f #f))
    (beg! ws)
    ;; `PO-1`: If `full-rt-rpc.ss` already dispatched GPU-prefill-overlapped `WSDeque`
    ;; corpus seeding for this exact `hist-ids` signature, skip redundant re-seeding
    ;; completely (`0.00 ms` on TTFT!); otherwise launch async seeding overlapped with Wave 0!
    (let ((preseeded? (and (pair? hist-ids) ((.@ jl pb-seed-sig-matches?) ws hist-ids))))
      (%seed-context-bridge-turn! ws rt-opt tg-opt em-st-opt hist-ids seed! preseeded?)
      (when (and (pair? hist-ids) (not preseeded?))
        ((.@ jl pb-seed-tokens-async!) ws hist-ids)))
    (when (and df-ok? ((.@ jl dflash-has-weights?) df))
      ((.@ jl dflash-set-governor!) df ((.@ jl pb-entropy-gov) ws))
      ((.@ jl pb-attach-dflash!) ws df)
      ((.@ jl dflash-rollback-ctx!) df (:- (gpu-prog-pos prog) :fixnum))
      (when (pair? hist-ids) ((.@ jl dflash-refresh-frspec!) df hist-ids))
      ;; Ground any remaining prompt tail (`min(gap, last-tap-rows)`) in ONE CB.
      ((.@ jl dflash-sync-prefill-context!) df))
    (dynamic-wind
      (lambda ()
        ((.@ jl pb-attach-entropy-sync!) ws
          (lambda (n-acc (acc-nodes #f))
            (poll-silicon-entropy! (poll-rows-fn n-acc n-acc) acc-nodes)))
        ;; Demand-driven Super32 sync strictly on actual `B == 1` waves (`Q6kContiguousBurstZeroModGqaAndB1TapeIsolationLaw.lean`).
        ((.@ jl pb-attach-b1-prepare!) ws
          (and s32b
               (lambda (p)
                 (when (and (fx>= p 1024)
                            (super32-layer-bank-has-admissible-layer? (:- s32b super32-layer-bank) p))
                   (super32-layer-bank-prepare-wave! (:- s32b super32-layer-bank) p 1 tenc: tenc))))))
      (lambda ()
        (if (actor-wave-pipeline-runtime-enabled?)
          (run-three-stage-actor-wave-pipeline!
            (make-actor-wave-pipeline-env
              prog tenc tjb-opt
              ws df df-ok? sens cb
              stab stab-disp cobs hring cgov
              ds-adv-egress! cac-obs-tok! cac-obs-piece! cac-on-exit! (and stab (.@ cac stats))
              bslv uma-geom s32b ast-d (lambda () ast-obs!)
              jl bf
              eos-ids first-in-tok max-tokens
              in-think? close-think-tok pc-bans
              tok-piece-fn
              emit-token! flush-wave! stop-check-fn broken-fn
              (lambda () (%full-rt-sensor-info-exhausted? c4-opt))
              poll-silicon-entropy! poll-rows-fn postwave-poll-req?
              %full-rt-refresh-bpat-plan!
              wave-entropy-polled-box
              ans-out ans-chars-box
              finish-kv-observe!
              worker-set-live-causal-stats! worker-set-live-bpat-stats!
              poll-ms-box
              on-think-close!-opt
              bt-pol
              (and exact-lossless? #t)))
    (let lp ((cur first-in-tok :- :fixnum)
             (emitted 0 :- :fixnum)
             (waves 0 :- :fixnum)
             (d-prop 0 :- :fixnum)
             (d-acc 0 :- :fixnum))
      (let* ((pos  (:- (gpu-prog-pos prog) :fixnum))
             (mseq (:- (gpu-prog-max-seq prog) :fixnum)))
        (if (or (fx>= emitted max-tokens)
                (fx>= (fx+ pos 1) mseq)
                (broken-fn)
                (stop-check-fn)
                (not (exec-residency-current-decode-wave-admit?)))
          (begin
            (fls! ws)
            (when ((.@ jl trace-jit?) tjb-opt)
              ((.@ jl trace-jit-flush-tail!) tjb-opt))
            (when cgov (worker-set-live-causal-stats! ((.@ cac stats) cgov)))
            (worker-set-live-beyond-transformer-stats! (beyond-transformer-session-stats bt-sess))
            (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
              (when (pre-wired-expert-slab-driver? pdrv)
                (pre-wired-expert-slab-driver-set-bt-mcde-active! pdrv #f)))
            (when (and bslv (fx> waves 0))
              (worker-set-live-bpat-stats! ((.@ bf stats) bslv)))
            (finish-kv-observe!)
            (log-decode-timing! emitted waves)
            (vector emitted waves d-prop d-acc (flmax 0.01 (fl- (%now-ms) t0))))
          (let ((rem (fxmax 1 (fxmin 32 (fx- max-tokens emitted)))))
            (when bslv (bf-enter! bslv))
            (let ((tw0 (%now-ms))
                  (eb0 (if df-ok? (df-eblk-fn df) 0)))
            (set-box! wave-entropy-polled-box #f)
            (let-values (((n-acc nanf _reg) (step! ws cur acc rem)))
              (let ((tw1 (%now-ms))
                    (eb1 (if df-ok? (df-eblk-fn df) 0)))
                (let ((dms (flmax 0.0 (fl- tw1 tw0))))
                  (cond
                    ((and (eq? _reg 'direct-b1) (fx> eb1 eb0))
                     (set! eb-cnt (fx+ eb-cnt 1)) (set! eb-ms (fl+ eb-ms dms)))
                    ((eq? _reg 'direct-b1)
                     (set! b1-cnt (fx+ b1-cnt 1)) (set! b1-ms (fl+ b1-ms dms)))
                    (else
                     (set! sp-cnt (fx+ sp-cnt 1)) (set! sp-ms (fl+ sp-ms dms))
                     (when (fx<= sp-cnt 6) (set! sp-regs (cons _reg sp-regs))))))
                (when bslv
                  (let ((w-us (fxmax 1 (inexact->exact (round (fl* (flmax 0.001 (fl- tw1 tw0)) 1000.0))))))
                    (bf-leave! bslv)
                    (bf-rec-tel! bslv 0 0 0 (fxmax 0 n-acc) w-us 0 (fx* (fxmax 0 n-acc) 1000) 64)
                    (when (fx= (fxand waves 15) 0)
                      (%full-rt-refresh-bpat-plan! prog bslv (fxmax 1 n-acc) uma-geom))))
                (let ((ts0 (%now-ms)))
              (if (or (fx<= n-acc 0) (fx> nanf 0))
                (begin
                  (fls! ws)
                  (when ((.@ jl trace-jit?) tjb-opt)
                    ((.@ jl trace-jit-flush-tail!) tjb-opt))
                  (vector emitted waves d-prop d-acc (flmax 0.01 (fl- (%now-ms) t0))))
                ;; Pre-Egress Stability Ordering (`turn-stability-stepper.ss`):
                ;; Evaluate `Runtime.DynamicalStability` + `CjkLoopObserver` +
                ;; `ReasoningCausalAntiCollapse` + strided residual tap observer
                ;; STRICTLY BEFORE `emit-token!` / `flush-wave!`.
                (let-values (((eff-n stop-by-stability? next-esc next-fc)
                              (if stab
                                (full-rt-step-decode-wave-stability!
                                  prog ws df sens stab cobs hring cgov
                                  stab-disp
                                  acc n-acc emitted waves
                                  in-think? close-think-tok eos-ids
                                  esc-used forced-closed?
                                  (lambda () (%full-rt-sensor-info-exhausted? c4-opt))
                                  bt-sess: bt-sess
                                  exact-lossless?: (and exact-lossless? #t))
                                (values n-acc #f esc-used forced-closed?))))
                  (set! esc-used next-esc)
                  (set! forced-closed? next-fc)
                  (let ((ts1 (%now-ms)))
                    (set! stab-ms (fl+ stab-ms (flmax 0.0 (fl- ts1 ts0))))
                    (let* ((spec-n  (fxmax 0 (fx- eff-n 1)))
                           (next-dp (fx+ d-prop (fxmax 0 (fx- n-acc 1))))
                           (next-da (fx+ d-acc spec-n)))
                      (let scan ((i 0 :- :fixnum) (em emitted :- :fixnum))
                        (if (fx>= i eff-n)
                          (begin
                            (flush-wave!)
                            (let ((tp0 (%now-ms)))
                              (set! emit-ms (fl+ emit-ms (flmax 0.0 (fl- tp0 ts1))))
                              ;; Fallback post-wave entropy poll strictly iff pre-commit sync did not run
                              ;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`: exactly-once invariant).
                              (when (postwave-poll-req? (unbox wave-entropy-polled-box))
                                (poll-silicon-entropy! (poll-rows-fn eff-n n-acc))))
                          (when stab
                            (ds-adv-egress! stab em))
                          (if stop-by-stability?
                            (if (and in-think? (fx>= close-think-tok 0) (fx< (fx+ em 2) max-tokens))
                              (begin
                                (set! in-think? #f)
                                (set! forced-closed? #t)
                                (beyond-transformer-session-exit-think! bt-sess)
                                (when (procedure? on-think-close!-opt)
                                  (on-think-close!-opt))
                                (pb-set-eos-redir! ws -1)
                                (when cobs (cjk-reset! cobs))
                                (when cgov (cac-on-exit! cgov))
                                (let ((eff-pc (if (pair? eos-ids) (append pc-bans eos-ids) pc-bans)))
                                  (when (pair? eff-pc)
                                    (pb-set-post-close! ws eff-pc)))
                                (emit-token! close-think-tok)
                                (flush-wave!)
                                (when stab (ds-adv-egress! stab (fx+ em 1)))
                                (lp close-think-tok (fx+ em 1) (fx+ waves 1) next-dp next-da))
                              (begin
                                (fls! ws)
                                (when ((.@ jl trace-jit?) tjb-opt)
                                  ((.@ jl trace-jit-flush-tail!) tjb-opt))
                                (finish-kv-observe!)
                                (log-decode-timing! em (fx+ waves 1))
                                (vector em (fx+ waves 1) next-dp next-da
                                        (flmax 0.01 (fl- (%now-ms) t0)))))
                            (lp (s32vector-ref acc (fx- eff-n 1))
                                em (fx+ waves 1) next-dp next-da)))
                        (let ((tk (s32vector-ref acc i)))
                          (when (and in-think? (fx>= close-think-tok 0) (fx= tk close-think-tok))
                            (set! in-think? #f)
                            (beyond-transformer-session-exit-think! bt-sess)
                            (when (procedure? on-think-close!-opt)
                              (on-think-close!-opt))
                            (pb-set-eos-redir! ws -1)
                            ;; Surgically rehabilitate all stale think-phase bans across phase boundary.
                            (when cobs (cjk-reset! cobs))
                            (when cgov (cac-on-exit! cgov))
                            ;; Arm structural empty-answer EOS barrier until >= 8 non-whitespace Answer
                            ;; tokens are emitted so `\n\n<eos>` right after `</think>` / `<channel|>` never
                            ;; collapses the turn to an empty answer.
                            (let ((eff-pc (if (and (fx< ans-nonws-emitted 8) (pair? eos-ids))
                                            (append pc-bans eos-ids)
                                            pc-bans)))
                              (when (pair? eff-pc)
                                (pb-set-post-close! ws eff-pc))))
                          (if (memv tk eos-ids)
                            (if (and in-think? (fx>= close-think-tok 0) (fx< (fx+ em 2) max-tokens))
                              ;; Never terminate with `closed=False, hanzi=0` on premature `<eos>` inside `<think>`:
                              ;; close `<think>` cleanly, rehabilitate think-phase bans, and continue into Answer!
                              (begin
                                (set! in-think? #f)
                                (set! forced-closed? #t)
                                (beyond-transformer-session-exit-think! bt-sess)
                                (when (procedure? on-think-close!-opt)
                                  (on-think-close!-opt))
                                (pb-set-eos-redir! ws -1)
                                (when cobs (cjk-reset! cobs))
                                (when cgov (cac-on-exit! cgov))
                                (let ((eff-pc (if (pair? eos-ids) (append pc-bans eos-ids) pc-bans)))
                                  (when (pair? eff-pc)
                                    (pb-set-post-close! ws eff-pc)))
                                (emit-token! close-think-tok)
                                (flush-wave!)
                                (when stab (ds-adv-egress! stab (fx+ em 1)))
                                (lp close-think-tok (fx+ em 1) (fx+ waves 1) next-dp next-da))
                              (begin
                                (flush-wave!)
                                (when stab
                                  (ds-adv-egress! stab em))
                                (fls! ws)
                                (when ((.@ jl trace-jit?) tjb-opt)
                                  ((.@ jl trace-jit-flush-tail!) tjb-opt))
                                (finish-kv-observe!)
                                (log-decode-timing! em (fx+ waves 1))
                                (vector em (fx+ waves 1) next-dp next-da
                                        (flmax 0.01 (fl- (%now-ms) t0)))))
                            (begin
                              ;; Single-pass UTF-8 token decode: reuse the decoded piece returned by
                              ;; `emit-token!` when available (`0` duplicate tokenizer decodes per token!).
                              (when cgov (cac-obs-tok! cgov tk))
                              (let* ((em-pc (emit-token! tk))
                                     (pc    (cond ((string? em-pc) em-pc)
                                                  (tok-piece-fn (tok-piece-fn tk))
                                                  (else ""))))
                                (when (fx> (string-length pc) 0)
                                  (beyond-transformer-observe-piece! bt-sess pc)
                                  (ast-obs! ast-d tk pc))
                                (when (and (not in-think?) (fx> (string-length pc) 0))
                                  (let ((ac (unbox ans-chars-box)))
                                    (when (fx< ac 4096)
                                      (display pc ans-out)
                                      (set-box! ans-chars-box (fx+ ac (string-length pc))))))
                                (when (and (not in-think?)
                                           (or (fx< close-think-tok 0) (not (fx= tk close-think-tok))))
                                  (set! ans-emitted (fx+ ans-emitted 1))
                                  (when (or (not tok-piece-fn) (%str-has-nonws? pc))
                                    (set! ans-nonws-emitted (fx+ ans-nonws-emitted 1))
                                    (when (fx= ans-nonws-emitted 8)
                                      (pb-set-post-close! ws pc-bans))))
                                (when (and cgov (fx> (string-length pc) 0))
                                  (cac-obs-piece! cgov pc)))
                              (if (or (broken-fn) (stop-check-fn))
                                (begin
                                  (flush-wave!)
                                  (when stab
                                    (ds-adv-egress! stab (fx+ em 1)))
                                  (fls! ws)
                                  (log-decode-timing! (fx+ em 1) (fx+ waves 1))
                                  (vector (fx+ em 1) (fx+ waves 1) next-dp next-da
                                          (flmax 0.01 (fl- (%now-ms) t0))))
                                (scan (fx+ i 1) (fx+ em 1))))))))))))))))))))))
      (lambda ()
        ((.@ jl pb-attach-entropy-sync!) ws #f)
        ((.@ jl pb-attach-b1-prepare!) ws #f)))))
