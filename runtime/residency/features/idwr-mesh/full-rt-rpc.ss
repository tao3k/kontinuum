;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Binary RPC Framing & Dispatch Shell (`runtime/residency/features/idwr-mesh/full-rt-rpc.ss`).
;;;   Strictly owns ONLY the 64B binary TCP wire protocol & opcode dispatch (`25..28`):
;;;     - 25 (`+op-idwr-full-prefill+`): [64B header + N UTF-8 bytes turns_wire] -> [64B reply]
;;;     - 26 (`+op-idwr-full-step+`):    [64B header] -> [64B reply + M UTF-8 bytes piece]
;;;     - 27 (`+op-idwr-full-stream+`):  [64B header + turns_wire + strat] -> streaming frames
;;;     - 28 (`+op-idwr-full-warm+`):    [64B header] -> Silence Warm single-flight dispatch
;;;   ALL slot lifecycle, Silence Warm phase sequencing, decode governance, and quiescent
;;;   maintenance live in canonical Yuanxu Features (`FullRtWorkerFeatures.`) and the
;;;   transport-agnostic `full-rt-slot-orchestrator.ss`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-submit-async! ws-pool-await-async!)
        (only-in :clan/poo/object .o .@ force-object)
        "full-rt-feature-assembly.ss"
        "runtime-module-graph.ss"
        "full-rt-slot-orchestrator.ss"
        "worker-tier1-trim-actor.ss"
        "quiescent-post-turn-actor.ss"
        "worker-acceleration-telemetry.ss"
        "turn-cert-observer.ss"
        "wave-session-runner.ss"
        "full-rt-rpc-client.ss"
        "full-rt-rpc-wire.ss"
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-prefill-cert-rank wave-gov-residency-invariant-collapse-cert-rank)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/prefix-lifecycle
                 full-rt-compute-async-prefetch-budget-mb)
        (only-in :tao3k/kontinuum/std/algorithms/resumable-wiring-and-holographic-moe-policy turn-release-once-next)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-footprint-kb)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 current-enable-thinking? model-session-encode-chat-tokens
                 model-session-graph model-session-vocab-size model-session-eos-ids
                 model-session-next-input-tok model-session-last-prompt-ids
                 model-session-decode-token->utf8!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq gpu-prog-has-recurrent? gpu-prog-oopp-compacted?)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-set-certificate!
                 pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-coal-ready?
                 pre-wired-expert-slab-driver-staging)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging? pre-wired-transient-staging-lumi-slab)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab lumi-nocache-slab?)
        (only-in :tao3k/kontinuum/runtime/wavefront/ontology-intent-hot-loader
                 ontology-intent-loader-for-prog)
        (only-in :tao3k/kontinuum/runtime/wavefront/ontology-session-surge-lease
                 ontology-session-surge-begin-turn!
                 ontology-session-surge-end-turn!
                 ontology-session-surge-close!)
        (only-in :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
                 StreamCertGovernancePolicy. resolve-stream-cert-governance
                 stream-cert-governance-config-caller-floor-rank
                 stream-cert-governance-config-protect-thinking?
                 stream-cert-governance-config-protect-code-fence?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/strategy-codec
                 slot-dfa-strategy?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 ecc-structural-decode-cert-rank)
        (only-in :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle
                 topic-lifecycle-begin-turn! topic-lifecycle-commit-turn! topic-lifecycle-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-on-turn-reset! c4-rewriter-stack-sync-hologram-after-prefill!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 make-metal-tape-encoder gpu-prog-sync-forced-span!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 +oopp-prefill-rc-timeout+ current-oopp-prefill-deadline-ms
                 oopp-prefill-default-timeout-ms oopp-prefill-effective-timeout-ms
                 current-oopp-post-chunk-hook current-oopp-post-chunk-tail-window oopp-prefill-enabled?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
                 current-structural-turn-envelope
                 org-layer-estimate-hit-layers)
        (only-in "../idwr-span-stream/structural-kv-trigger.ss"
                 structural-kv-pool? structural-kv-pool-last-hit-mode
                 structural-kv-pool-last-blit-ms structural-kv-pool-last-dred-inv)
        (only-in "../idwr-span-stream/span-stream.ss"
                 current-preencoded-prompt-cache
                 make-full-rt-worker-state full-rt-worker-close! full-rt-worker-active?
                 full-rt-worker-evict-prefix-cache! full-rt-worker-prefix-stats
                 full-rt-worker-ctx full-rt-worker-ctx-rt full-rt-worker-ctx-mu
                 full-rt-worker-ctx-live-kv-rev full-rt-worker-ctx-live-kv-rev-set!
                 full-rt-worker-ctx-live-kv-len full-rt-worker-ctx-live-kv-len-set!
                 full-rt-worker-ctx-c4-stack full-rt-worker-ctx-trace-jit
                 full-rt-worker-ctx-spine-slab-ledger full-rt-worker-ctx-structural-kv
                 full-rt-worker-ctx-emmu-org-gql full-rt-worker-ctx-emmu-org-gql-set!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/engine resolve-decode-strategy)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
                 make-default-epistemic-hooks epistemic-decode-run!
                 epistemic-decode-telemetry-tokens-emitted epistemic-decode-telemetry-l3-neural-waves
                 epistemic-decode-telemetry-lazy-kv-sync-waves epistemic-decode-telemetry-tier0-forced-tokens
                 epistemic-decode-telemetry-l0-tlb-tokens epistemic-decode-telemetry-nsr
                 epistemic-decode-telemetry-elapsed-ms)
        (only-in :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
                 default-vsync-pre-wave-guard vsync-pre-wave-guard-bank)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/core
                 residency-wave-guard-snapshot-budget residency-wave-budget-admit-gpu-wave?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  (import: "full-rt-rpc-client.ss") FullRtWorkerFeatures. full-rt-compute-async-prefetch-budget-mb
  make-full-rt-worker-state full-rt-worker-close! full-rt-worker-active?
  full-rt-worker-evict-prefix-cache! full-rt-worker-prefix-stats
  full-rt-worker-handle-prefill! full-rt-worker-handle-step!
  full-rt-worker-handle-stream! full-rt-worker-handle-warm!
  make-full-rt-direct-host full-rt-direct-dispatch-frame! full-rt-direct-host-close!
  +egress-inline-write-cap+ egress-use-inline-write?
  full-rt-rpc-io-fault-count reset-full-rt-rpc-io-fault-count!)

(defrules %feat ()
  ((_ feat-slot member-slot arg ...)
   ((.@ (.@ FullRtWorkerFeatures. feat-slot) member-slot) arg ...)))

;; Opcode 27 (`+op-idwr-full-stream+`): Thin TCP burst-stream frame wrapper
;; delegating all decode/residency/quiescent logic to `full-rt-slot-orchestrator.ss`.
(def (full-rt-worker-handle-stream! host st conn req seq close-moe-fn)
  (with-catch
    (lambda (e)
      (display "[full-rt-worker] stream error: " (host-console-error-port))
      (display-exception e (host-console-error-port))
      (let* ((os   (open-output-string))
             (_    (display-exception e os))
             (emsg (get-output-string os))
             (ebuf (string->utf8 emsg))
             (elen (fxmin 1024 (u8vector-length ebuf)))
             (ecod (if (str-find-sub emsg "host-uma-acquire-model-lease!") 1 4)))
        (%full-rt-rpc-step! "stream-error-reply" (lambda ()
          (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list ecod elen)) ebuf elen)
          (force-output conn)))))
    (lambda ()
      (let* ((slot      (max 1 (%get-u32 req 4)))
             (tlen      (%get-u32 req 5))
             (req-max   (max 1 (min 65536 (%get-u32 req 6))))
             (temp      (exact->inexact (/ (%get-u32 req 7) 1000.0)))
             (seed      (max 1 (%get-u32 req 8)))
             (slen      (%get-u32 req 9))
             (th-wire   (%get-u32 req 10))
             (effort-w  (%get-u32 req 11))
             (sflags    (%get-u32 req 12))
             (exact-l?  (full-rt-stream-flags-exact-lossless? sflags))
             (think-val (cond ((= th-wire 1) #t) ((= th-wire 2) #f) (else (current-enable-thinking?))))
             (tbuf      (if (> tlen 0) (%read-exact-bytes conn tlen) (make-u8vector 0)))
             (sbuf      (if (> slen 0) (%read-exact-bytes conn slen) (make-u8vector 0)))
             (turns-str (if tbuf (utf8->string tbuf) ""))
             (strat-nm  (if (and sbuf (> slen 0)) (utf8->string sbuf) "tree-spec"))
             (entry     (assv slot (.@ host profile-registry))))
        (if (not entry)
          (begin
            (host-port-write-subu8vector! (%enc-frame +op-idwr-full-stream+ seq 2 '(0)) 0 64 conn)
            (force-output conn))
          (let ((turn-rel?     (make-atomic-fxbox 0))
                (quiescent-job #f)
                (my-kv-gen     (fx+ (atomic-fxbox-fetch-add! %full-rt-kv-gen 1 (memory-order acquire-release)) 1)))
            (def (release-turn-once!)
              (if (fx= (atomic-fxbox-swap! turn-rel? 1 (memory-order acquire-release)) 0)
                (let-values (((_r nxt) (turn-release-once-next #f (:- (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) :fixnum))))
                  (atomic-fxbox-fetch-sub! %full-rt-active-turns 1 (memory-order acquire-release)) nxt)
                (:- (atomic-fxbox-ref %full-rt-active-turns (memory-order acquire)) :fixnum)))
            (atomic-fxbox-fetch-add! %full-rt-active-turns 1 (memory-order acquire-release))
            (%feat silence-warm enter-live-turn! %full-rt-silence-warm)
            (try
              (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                (let* ((t0        (full-rt-slot-now-us))
                       (slot-pid  (list-ref (cdr entry) 0))
                       (gguf      (list-ref (cdr entry) 1))
                       (use-span? (or (string=? strat-nm "span-first") (string=? strat-nm "span")))
                       (strat     (with-catch (lambda (_) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (resolve-decode-strategy "tree-spec"))
                                              (lambda () (resolve-decode-strategy strat-nm)))))
                  (full-rt-ensure-slot-session-locked! host st slot gguf close-moe-fn %full-rt-silence-warm %full-rt-rpc-step!)
                  (let* ((rt-c   (full-rt-worker-ctx-rt st))
                         (prog-c (and rt-c (model-session-graph rt-c)))
                         (pdrv-c (and prog-c (pre-wired-expert-slab-driver-for-prog prog-c))))
                    (when (and rt-c (or (not (active-idwr-runtime-module-plan))
                                        (and prog-c (not (full-rt-slot-resolved-dflash-path prog-c)))))
                      (full-rt-resolve-and-publish-slot-module-plan! rt-c pdrv-c slot-pid gguf)))
                  (let ((bk (full-rt-ensure-slot-backend-locked! st strat use-span?)))
                    (full-rt-refresh-open-breaker-locked!)
                    (if (not (residency-wave-budget-admit-gpu-wave? (residency-wave-guard-snapshot-budget)))
                      (let* ((det (string-append "CB-ATOM-1 " (full-rt-breaker-deny-detail)))
                             (db  (string->utf8 det)) (dl (fxmin 1024 (u8vector-length db))))
                        (display (string-append "[full-rt-worker] stream pre-turn breaker denied (" det ")\n") (host-console-error-port))
                        (force-output (host-console-error-port))
                        (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list 2 dl)) db dl)
                        (force-output conn))
                      (let ((topic-open? #f)
                            (oeh-focals  (list (if (and (string? slot-pid) (fx> (string-length slot-pid) 0)) slot-pid "reasoning-turn"))))
                        (let ((c4-pre (full-rt-worker-ctx-c4-stack st)))
                          (when (c4-rewriter-stack? c4-pre) (c4-rewriter-stack-on-turn-reset! c4-pre)))
                        (let ((rt-pre (full-rt-worker-ctx-rt st)))
                          (when rt-pre
                            (let* ((prog-pre (model-session-graph rt-pre))
                                   (pdrv-pre (pre-wired-expert-slab-driver-for-prog prog-pre))
                                   (dec-rk0  (wave-gov-residency-invariant-collapse-cert-rank
                                               (and pdrv-pre #t) #t 0
                                               (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum)))
                                   (pf-rk    (wave-gov-prefill-cert-rank (and pdrv-pre #t) dec-rk0)))
                              (when pdrv-pre
                                (cond
                                  ((fx= pf-rk 0) (pre-wired-expert-slab-driver-set-certificate! pdrv-pre BoundedKlCert.))
                                  ((fx= pf-rk 1) (pre-wired-expert-slab-driver-set-certificate! pdrv-pre ArgmaxInvariantCert.))
                                  ((fx>= pf-rk 2) (pre-wired-expert-slab-driver-set-certificate! pdrv-pre ZeroUlpExactCert.))))
                              (let-values (((t-shift? _t-rec _t-recalled? _t-ff)
                                            (topic-lifecycle-begin-turn!
                                              prog-pre turns-str (full-rt-worker-ctx-live-kv-len st)
                                              tenant-domain: "worker-chat" slot-id: slot corpus-epoch: 1)))
                                (set! topic-open? #t)
                                ;; Derive conversation-root concept key from the first turn segment of `turns-str`
                                ;; (delimited by `\x01` in OpenAI chat encoding): identical across multi-turn
                                ;; continuations (`RETAIN_AND_REFRESH`, 0 redundant reloads) and distinct on a
                                ;; new conversation or topic shift (`CONTRACT_TO_BASE_FLOOR`, zero zombies).
                                (let* ((n-ts  (if (string? turns-str) (string-length turns-str) 0))
                                       (root-seg
                                         (if (fx<= n-ts 0)
                                           ""
                                           (let* ((st0 (if (char=? (string-ref turns-str 0) (integer->char 1)) 1 0))
                                                  (en0 (let slp ((i st0))
                                                         (cond ((fx>= i n-ts) n-ts)
                                                               ((char=? (string-ref turns-str i) (integer->char 1)) i)
                                                               (else (slp (fx+ i 1)))))))
                                             (substring turns-str st0 (fxmin en0 (fx+ st0 256)))))))
                                  (when (fx> (string-length root-seg) 0)
                                    (set! oeh-focals
                                      (list (string-append "session:" (number->string (equal?-hash root-seg)))))))
                                (when (and pdrv-pre
                                           (let ((stg-p (pre-wired-expert-slab-driver-staging pdrv-pre)))
                                             (and (pre-wired-transient-staging? stg-p)
                                                  (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg-p)))))
                                  (let ((obk (ontology-intent-loader-for-prog prog-pre)))
                                    (when obk
                                      (ontology-session-surge-begin-turn!
                                        obk oeh-focals
                                        same-topic?: (not t-shift?)
                                        demand-bps: (if think-val 9500 9000))))))
                              ;; Attach cached `.kdfl` DFlash after Tri-Tier surge expand and strictly before
                              ;; Turn 1 prefill (`TTP-4a/b`) so Turn 1 captures taps + prewarms `FR-Spec 88K`.
                              (full-rt-slot-maybe-attach-dflash-immediate! st rt-pre prog-pre slot-pid %full-rt-rpc-step!))))
                        (let* ((tf0     (full-rt-slot-now-us))
                               (rt-pre0 (full-rt-worker-ctx-rt st))
                               (em-st   (or (full-rt-worker-ctx-emmu-org-gql st)
                                            (let ((ns (%feat idwr-context-folding create-state)))
                                              (set! (full-rt-worker-ctx-emmu-org-gql st) ns) ns)))
                               (mseq0   (if rt-pre0 (:- (gpu-prog-max-seq (model-session-graph rt-pre0)) :fixnum) 8192))
                               (pe-box  #f)
                               (elen-fn (and rt-pre0
                                             (lambda (w)
                                               (let ((ids (model-session-encode-chat-tokens rt-pre0 w think-val)))
                                                 (set! pe-box (vector w (and think-val #t) ids))
                                                 (length ids))))))
                          (let-values (((eff-turns _f-cnt _m-cnt) (%feat idwr-context-folding prepare-turns! em-st turns-str mseq0 elen-fn)))
                            (set! turns-str eff-turns)
                            (let* ((turn-env    (%feat idwr-context-folding build-structural-envelope turns-str))
                                   (env-pf-raw  (getenv "KONTINUUM_PREFILL_TIMEOUT_MS" #f))
                                   (pg-pre0     (and rt-pre0 (model-session-graph rt-pre0)))
                                   (pdrv-pre0   (and pg-pre0 (pre-wired-expert-slab-driver-for-prog pg-pre0)))
                                   (inram-pre?  (and pdrv-pre0 (pre-wired-expert-slab-driver-inram-strided? pdrv-pre0)))
                                   (est-pf-toks (if (and (vector? pe-box) (list? (vector-ref pe-box 2)))
                                                  (length (vector-ref pe-box 2))
                                                  (string-length eff-turns)))
                                   ;; NEVER enforce a hardcoded wall-clock prefill abort by default:
                                   ;; healthy forward-progress prefill runs to completion (`pf-dl-ms = #f`)
                                   ;; unless the caller explicitly sets `KONTINUUM_PREFILL_TIMEOUT_MS > 0`.
                                   (base-pf-ms  (if (string? env-pf-raw)
                                                  (oopp-prefill-default-timeout-ms)
                                                  0.0))
                                   (pf-budget-ms (oopp-prefill-effective-timeout-ms base-pf-ms est-pf-toks inram-pre?))
                                   (tf-ms (quotient (max 0 (- (full-rt-slot-now-us) tf0)) 1000))
                                   (tl0   (full-rt-slot-now-us)))
                              ;; `PO-1`: Overlap all 4 strictly disjoint CPU corpus indexers (`jacobi`,
                              ;; `suffix`, `mb-pool`, `trace-jit+ec`) on Chase-Lev `WSDeque` Actors WITH
                              ;; Metal GPU prefill whenever `pe-box` already tokenized `ids` (`0.00 ms` TTFT tax!).
                              (when (and pg-pre0 (vector? pe-box) (fx= (vector-length pe-box) 3)
                                         (string? (vector-ref pe-box 0))
                                         (string=? (vector-ref pe-box 0) turns-str)
                                         (list? (vector-ref pe-box 2)))
                                (full-rt-wave-session-preseed-async! pg-pre0 (vector-ref pe-box 2)))
                              (let-values (((ntoks saved-toks)
                                            (let* ((rt0 (full-rt-worker-ctx-rt st))
                                                   (pg0 (and rt0 (model-session-graph rt0)))
                                                   (dfh (and pg0 (full-rt-wave-session-dflash-post-chunk-hook pg0)))
                                                   (dfw (if pg0 (full-rt-wave-session-dflash-post-chunk-window pg0) 0))
                                                   (pf-dl-ms (and (fl> pf-budget-ms 0.0)
                                                                  (fl+ (fl* 1000.0 (:- (exact->inexact (host-clock-now-s)) :flonum)) pf-budget-ms))))
                                              (parameterize ((current-enable-thinking? think-val)
                                                             (current-oopp-prefill-deadline-ms pf-dl-ms)
                                                             (current-preencoded-prompt-cache pe-box)
                                                             (current-structural-turn-envelope turn-env)
                                                             (current-oopp-post-chunk-hook dfh)
                                                             (current-oopp-post-chunk-tail-window dfw))
                                                (%feat idwr-span-stream begin-chat-lcp-locked! st turns-str)))))
                                (let* ((tl-ms (quotient (max 0 (- (full-rt-slot-now-us) tl0)) 1000))
                                       (ts0   (full-rt-slot-now-us))
                                       (rt    (full-rt-worker-ctx-rt st))
                                       (prog  (model-session-graph rt))
                                       (_hs   (let ((c4-p (full-rt-worker-ctx-c4-stack st)))
                                                (when (> ntoks 0) (full-rt-wave-session-sync-dflash-prefill! prog saved-toks))
                                                (when (and (> ntoks 0) (c4-rewriter-stack? c4-p))
                                                  (c4-rewriter-stack-sync-hologram-after-prefill! c4-p (make-metal-tape-encoder prog))
                                                  (%feat idwr-span-stream sync-spine-anchors-locked! st slot saved-toks ntoks turns-str think-val)
                                                  (%feat idwr-context-folding sync-anchors! (full-rt-worker-ctx-emmu-org-gql st) c4-p ntoks))))
                                       (ts-ms (quotient (max 0 (- (full-rt-slot-now-us) ts0)) 1000))
                                       (sk-st (full-rt-worker-ctx-structural-kv st))
                                       (hmode (if (structural-kv-pool? sk-st)
                                                (symbol->string (structural-kv-pool-last-hit-mode sk-st))
                                                "mode-0-prefix"))
                                       (bms   (if (structural-kv-pool? sk-st)
                                                (inexact->exact (round (structural-kv-pool-last-blit-ms sk-st)))
                                                0))
                                       (dinv  (if (structural-kv-pool? sk-st)
                                                (structural-kv-pool-last-dred-inv sk-st)
                                                0))
                                       (oopp? (if (and prog (gpu-prog-oopp-compacted? prog)) "1" "0"))
                                       (lays-s (let-values (((lh lt) (org-layer-estimate-hit-layers turn-env saved-toks ntoks)))
                                                 (if (fx> lt 0)
                                                   (string-append " layers=" (number->string lh) "/" (number->string lt))
                                                   "")))
                                       (_tlog (begin
                                                (display (string-append "[turn-timing] slot=" (number->string slot)
                                                                        " fold=" (number->string tf-ms) "ms"
                                                                        " lcp_prefill=" (number->string tl-ms) "ms"
                                                                        " saved=" (number->string saved-toks) "/" (number->string ntoks)
                                                                        " mode=" hmode
                                                                        lays-s
                                                                        " blit=" (number->string bms) "ms"
                                                                        " dred_inv=" (number->string dinv)
                                                                        " oopp_comp=" oopp?
                                                                        " sync=" (number->string ts-ms) "ms\n")
                                                         (host-console-error-port))
                                                (force-output (host-console-error-port))))
                                       (vs   (model-session-vocab-size rt))
                                       (dt   (max 1 (- (full-rt-slot-now-us) t0)))
                                       (rss0 (quotient (host-os-port-footprint-kb) 1024)))
                                  (if (<= ntoks 0)
                                    (begin
                                      (when topic-open?
                                        (topic-lifecycle-commit-turn! prog #f
                                          sediment-path: (host-storage-path-expand "nd11-base-core-sediment.sexp" (path-directory gguf))
                                          topic-sediment-path: (host-storage-path-expand "nd13-topic-sediment.sexp" (path-directory gguf))))
                                      (when (fx= ntoks +oopp-prefill-rc-timeout+)
                                        (set! (full-rt-worker-ctx-live-kv-rev st) '())
                                        (set! (full-rt-worker-ctx-live-kv-len st) 0))
                                      (full-rt-wave-session-rollback-dflash! prog (:- (gpu-prog-pos prog) :fixnum))
                                      (display (string-append "[full-rt-worker] stream begin-chat failed ntoks=" (number->string ntoks) "\n") (host-console-error-port))
                                      (force-output (host-console-error-port))
                                      (cond
                                        ((fx= ntoks +oopp-prefill-rc-timeout+)
                                         (let* ((det (string-append "PREFILL_TIMEOUT: exceeded "
                                                                    (number->string (inexact->exact (round pf-budget-ms)))
                                                                    "ms prefill deadline (elapsed="
                                                                    (number->string (quotient dt 1000))
                                                                    "ms; aborted & rolled back cleanly)"))
                                                (db  (string->utf8 det)) (dl (fxmin 1024 (u8vector-length db))))
                                           (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list 5 dl)) db dl)
                                           (force-output conn)))
                                        ((fx= ntoks -99)
                                         (let* ((det (string-append "span-stream " (full-rt-breaker-deny-detail)))
                                                (db  (string->utf8 det)) (dl (fxmin 1024 (u8vector-length db))))
                                           (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq 2 (list 2 dl)) db dl)
                                           (force-output conn)))
                                        (else
                                         (host-port-write-subu8vector! (%enc-frame +op-idwr-full-stream+ seq 2 (list 3 (fxmax 0 (fx- 0 ntoks)))) 0 64 conn)
                                         (force-output conn))))
                                    (let* ((kv-rem       (fxmax 1 (fx- (fx- (:- (gpu-prog-max-seq prog) :fixnum)
                                                                            (:- (gpu-prog-pos prog) :fixnum)) 1)))
                                           (max-toks     (fxmax 1 (fxmin req-max kv-rem)))
                                           (pos-before   (full-rt-worker-ctx-live-kv-len st))
                                           (first-in-tok (:- (model-session-next-input-tok rt) :fixnum))
                                           (emitted-rev  (make-atomic-box '()))
                                           (out-u8       (make-u8vector 256 0))
                                           (wave-buf-a   (make-u8vector 24576 0))
                                           (wave-buf-b   (make-u8vector 24576 0))
                                           (wave-front   (make-atomic-box wave-buf-a))
                                           (wave-back    (make-atomic-box wave-buf-b))
                                           (egress-h     (make-atomic-box #f))
                                           (wave-pos     (make-atomic-box 0))
                                           (wave-rss     (make-atomic-box rss0))
                                           (step-box     (make-atomic-box 0))
                                           (broken?      (make-atomic-box #f))
                                           ;; Ordered Single-Inflight Async Egress (`RegShareGqaAsyncEgressAndCacFuzzySafety.lean`
                                           ;; Theorems 10-13): strictly drains any prior in-flight `WSDeque` TCP flush FIRST
                                           ;; (guaranteeing zero concurrent socket writes & exact FIFO order), swaps front/back
                                           ;; buffers O(1) zero-copy, and overlaps TCP write + flush with Wave `W+1` GPU verify!
                                           (drain-egress!
                                             (lambda ()
                                               (let ((h (atomic-box-ref egress-h)))
                                                 (when h
                                                   (atomic-box-set! egress-h #f)
                                                   (with-catch
                                                     (lambda (_) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (atomic-box-set! broken? #t))
                                                     (lambda () (ws-pool-await-async! h)))))))
                                           (flush-wave!
                                             (lambda ()
                                               (let ((wlen (atomic-box-ref wave-pos)))
                                                 (when (and (> wlen 0) (not (atomic-box-ref broken?)))
                                                   (drain-egress!)
                                                   (unless (atomic-box-ref broken?)
                                                     (let ((cur-front (atomic-box-ref wave-front))
                                                           (procs     (fxmax 1 (##current-vm-processor-count))))
                                                       (if (egress-use-inline-write? wlen procs)
                                                         (begin
                                                           (atomic-box-set! wave-pos 0)
                                                           (with-catch
                                                             (lambda (_)
                                                               (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed))
                                                               (atomic-box-set! broken? #t))
                                                             (lambda ()
                                                               (host-port-write-subu8vector! cur-front 0 wlen conn)
                                                               (force-output conn))))
                                                         (let ((cur-back (atomic-box-ref wave-back)))
                                                           (atomic-box-set! wave-pos 0)
                                                           (atomic-box-set! wave-front cur-back)
                                                           (atomic-box-set! wave-back cur-front)
                                                           (let ((h (default-ws-pool-submit-async!
                                                                      1 1
                                                                      (lambda (_tid _scratch _lo _hi)
                                                                        (with-catch
                                                                          (lambda (_) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (atomic-box-set! broken? #t))
                                                                          (lambda ()
                                                                            (host-port-write-subu8vector! cur-front 0 wlen conn)
                                                                            (force-output conn))))
                                                                      1)))
                                                             (atomic-box-set! egress-h h)))))))))))
                                      (host-port-write-subu8vector!
                                        (%enc-frame +op-idwr-full-stream+ seq 1 (list slot vs ntoks dt rss0 (fxmin ntoks (fxmax 0 saved-toks))))
                                        0 64 conn)
                                      (force-output conn)
                                      (let* ((host-step-cnt-box (.@ host step-cnt-box))
                                             (think-classify!   (.@ (.@ FullRtWorkerFeatures. think-oopp) classify-token!))
                                             (append-frame!
                                              (lambda (tok-id buf off len (st-code +stream-status-token+))
                                                (unless (atomic-box-ref broken?)
                                                  (let* ((st-i (atomic-box-ref step-box)) (need (+ 64 len)))
                                                    (atomic-box-set! step-box (+ st-i 1))
                                                    (atomic-box-update! host-step-cnt-box (lambda (cur) (+ cur 1)))
                                                    (when (> (+ (atomic-box-ref wave-pos) need) 24576) (flush-wave!))
                                                    (unless (atomic-box-ref broken?)
                                                      (let ((wo (atomic-box-ref wave-pos))
                                                            (wb (atomic-box-ref wave-front)))
                                                        (%enc-frame-4words-into! wb wo +op-idwr-full-stream+ seq st-code tok-id st-i len (atomic-box-ref wave-rss))
                                                        (when (> len 0) (subu8vector-move! buf off (+ off len) wb (+ wo 64)))
                                                        (atomic-box-set! wave-pos (+ wo need))))))))
                                             (emit-text-str! (lambda (txt) (%feat idwr-natural-fork emit-text! txt broken? (lambda (u8 off len) (append-frame! 0 u8 off len)) flush-wave!)))
                                             (nf-box (make-atomic-box #f))
                                             (tb-box (make-atomic-box (%feat idwr-natural-fork make-trigger-b-state prog turns-str max-toks temp think-val strat-nm)))
                                             (gov-cfg (resolve-stream-cert-governance StreamCertGovernancePolicy.))
                                             (span-pt? (and (stream-cert-governance-config-protect-thinking? gov-cfg) (not (%feat think-oopp allow-think-bkl?))))
                                             (span-pc? (stream-cert-governance-config-protect-code-fence? gov-cfg))
                                             (cb-box (make-atomic-box #f)) (tg-box (make-atomic-box #f)) (ans-cert-box (make-atomic-box #f))
                                             (think-tok-cnt (make-atomic-fxbox 0))
                                             (ans-pcs-rev   (make-atomic-box '()))
                                             (cert-obs (create-turn-cert-observer (and think-val #t) span-pt? span-pc? cb-box ans-cert-box))
                                             (emit-token!
                                              (lambda (tok-id)
                                                (atomic-box-update! emitted-rev (lambda (cur) (cons tok-id cur)))
                                                (let* ((plen  (if (atomic-box-ref broken?) 0 (model-session-decode-token->utf8! rt tok-id #f out-u8)))
                                                       (piece (if (> plen 0) (utf8-decode-slice out-u8 0 plen) ""))
                                                       (tg-cur (atomic-box-ref tg-box)))
                                                  (let-values (((phase cl-now? eff-p)
                                                                (if tg-cur (think-classify! tg-cur tok-id piece) (values 'content #f piece))))
                                                    (cond
                                                      ((eq? phase 'reasoning)
                                                       (atomic-fxbox-fetch-add! think-tok-cnt 1 (memory-order relaxed)))
                                                      ((and (eq? phase 'content) (fx> (string-length eff-p) 0))
                                                       (atomic-box-update! ans-pcs-rev (lambda (cur) (cons eff-p cur)))))
                                                    (when cl-now?
                                                      (turn-cert-observer-on-think-close! cert-obs))
                                                    (unless (atomic-box-ref broken?)
                                                      (when (> plen 0)
                                                        (turn-cert-observer-on-piece! cert-obs piece)
                                                        (when (and (or (string=? strat-nm "natural-fork") (string=? strat-nm "mimo-fork")) (atomic-box-ref tb-box))
                                                          (%feat idwr-natural-fork observe-b1-token! (atomic-box-ref tb-box) tok-id piece)))
                                                      (unless (eq? phase 'drop)
                                                        (let ((st-c (if (eq? phase 'reasoning) +stream-status-reasoning+ +stream-status-token+)))
                                                          (if (string=? eff-p piece)
                                                            (append-frame! tok-id out-u8 0 plen st-c)
                                                            (let ((eb (string->utf8 eff-p)))
                                                              (append-frame! tok-id eb 0 (u8vector-length eb) st-c))))))
                                                    piece))))
                                             (use-pb? (or (string=? strat-nm "epistemic") (string=? strat-nm "forced-first")))
                                             (use-ecc? (%feat idwr-nodecode-collapse strategy? strat-nm))
                                             (tel-summary
                                              (cond
                                                (use-ecc?
                                                 (let ((structured-think?
                                                         (and think-val
                                                              (or (slot-dfa-strategy? strat-nm)
                                                                  (and (fx>= (string-length strat-nm) 12)
                                                                       (string=? (substring strat-nm 0 12) "ecc-holedag:"))))))
                                                   (if structured-think?
                                                     (full-rt-run-think-then-grammar-turn!
                                                       st rt prog bk strat strat-nm slot-pid
                                                       first-in-tok max-toks temp seed think-val effort-w
                                                       gov-cfg pos-before
                                                       emit-text-str! emit-token! flush-wave!
                                                       (lambda () (atomic-box-ref broken?))
                                                       emitted-rev tg-box
                                                       (full-rt-wave-session-make-open-span-runner
                                                         rt prog temp (full-rt-worker-ctx-c4-stack st))
                                                       (lambda () (turn-cert-observer-on-think-close! cert-obs))
                                                       exact-lossless?: exact-l?)
                                                     (begin
                                                       ;; `SG-1`: Synchronize `pdrv` decode certificate (`BoundedKl` wave-union
                                                       ;; on in-RAM coalesced DFlash non-recurrent turns) instead of staying
                                                       ;; stuck at prefill `ZeroUlpExactCert.`.
                                                       (let ((pdrv-e (pre-wired-expert-slab-driver-for-prog prog)))
                                                         (when pdrv-e
                                                           (let* ((rk (ecc-structural-decode-cert-rank
                                                                        #t
                                                                        (and (pre-wired-expert-slab-driver-inram-strided? pdrv-e) #t)
                                                                        (and (full-rt-wave-session-dflash-active? prog) #t)
                                                                        (and (pre-wired-expert-slab-driver-coal-ready? pdrv-e) #t)
                                                                        (and (gpu-prog-has-recurrent? prog) #t)
                                                                        (stream-cert-governance-config-caller-floor-rank gov-cfg)
                                                                        (:- (.@ WaveExecutionGovernorSpec. prewired-decode-min-cert-rank) :fixnum))))
                                                             (pre-wired-expert-slab-driver-set-certificate!
                                                               pdrv-e
                                                               (cond ((fx>= rk 2) ZeroUlpExactCert.)
                                                                     ((fx= rk 1)  ArgmaxInvariantCert.)
                                                                     (else        BoundedKlCert.))))))
                                                       (%feat idwr-nodecode-collapse run-stream!
                                                         rt prog bk strat-nm first-in-tok max-toks temp seed
                                                         emit-text-str! emit-token! flush-wave!
                                                         (full-rt-wave-session-make-open-span-runner
                                                           rt prog temp (full-rt-worker-ctx-c4-stack st)))))))
                                                (use-span?
                                                 (let-values (((tsum sp-brk?) (%feat idwr-span-stream run-span-first-stream! st bk conn seq +op-idwr-full-stream+ +stream-status-token+ %enc-frame %write-frame+payload! wave-buf-a out-u8 rss0 (.@ host step-cnt-box) max-toks temp seed)))
                                                   (when sp-brk? (atomic-box-set! broken? #t)) tsum))
                                                (use-pb?
                                                 (let* ((tenc (make-metal-tape-encoder prog)) (guard (default-vsync-pre-wave-guard))
                                                        (hooks (make-default-epistemic-hooks 2200000000 #f #f #f #f (lambda (toks-s32 n run-lm) (gpu-prog-sync-forced-span! prog tenc toks-s32 n run-lm)) #f (vsync-pre-wave-guard-bank guard)))
                                                        (ep-tel (epistemic-decode-run! bk hooks first-in-tok (model-session-last-prompt-ids rt) max-toks temp seed (lambda (tk) (emit-token! tk) (flush-wave!)))))
                                                   (vector (epistemic-decode-telemetry-tokens-emitted ep-tel) (fx+ (epistemic-decode-telemetry-l3-neural-waves ep-tel) (epistemic-decode-telemetry-lazy-kv-sync-waves ep-tel))
                                                           (epistemic-decode-telemetry-tier0-forced-tokens ep-tel) (epistemic-decode-telemetry-l0-tlb-tokens ep-tel)
                                                           (inexact->exact (round (* (epistemic-decode-telemetry-nsr ep-tel) 100.0))) (inexact->exact (round (epistemic-decode-telemetry-elapsed-ms ep-tel))))))
                                                (else
                                                 (full-rt-run-standard-decode-turn!
                                                   st rt prog bk strat strat-nm slot-pid
                                                   turns-str first-in-tok max-toks temp seed think-val effort-w
                                                   gov-cfg span-pt?
                                                   emit-text-str! emit-token! flush-wave! (lambda () (atomic-box-ref broken?))
                                                   emitted-rev nf-box tb-box cb-box tg-box ans-cert-box
                                                   (lambda () (turn-cert-observer-on-think-close! cert-obs))
                                                   exact-lossless?: exact-l?))))
                                             (_kv-sync (cond
                                                         (use-ecc?
                                                          (%full-rt-sync-ecc-live-kv-locked! st prog pos-before))
                                                         ((not use-span?)
                                                          (full-rt-sync-stream-live-kv-locked! st pos-before first-in-tok (atomic-box-ref emitted-rev)))))
                                             (_tl-cmit (topic-lifecycle-commit-turn! prog (not (atomic-box-ref broken?))
                                                         sediment-path: (host-storage-path-expand "nd11-base-core-sediment.sexp" (path-directory gguf))
                                                         topic-sediment-path: (host-storage-path-expand "nd13-topic-sediment.sexp" (path-directory gguf))))
                                             (eos-len (if (atomic-box-ref broken?) 0 (model-session-decode-token->utf8! rt 0 #t out-u8)))
                                             (rss-end (quotient (host-os-port-footprint-kb) 1024)))
                                        (%feat idwr-span-stream drain-evict-locked! st)
                                        (flush-wave!)
                                        (drain-egress!)
                                        (unless (atomic-box-ref broken?)
                                          (when (> eos-len 0)
                                            (with-catch
                                              (lambda (_e) (atomic-fxbox-fetch-add! %full-rt-rpc-io-faults 1 (memory-order relaxed)) (atomic-box-set! broken? #t) (void))
                                              (lambda () (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq +stream-status-token+ (list 0 (atomic-box-ref step-box) eos-len rss-end)) out-u8 eos-len))))
                                          (let* ((emitted-n (vector-ref tel-summary 0)) (em-rev (atomic-box-ref emitted-rev))
                                                 (eos-hit? (and (pair? em-rev) (memv (car em-rev) (model-session-eos-ids rt))))
                                                 (fr-code (if (and (not eos-hit?) (fx>= emitted-n max-toks)) 1 0))
                                                 (egov-opt (and (fx>= (vector-length tel-summary) 7) (vector-ref tel-summary 6)))
                                                 (cb-opt (and (fx>= (vector-length tel-summary) 8) (vector-ref tel-summary 7)))
                                                 (meta-u8 (let-values (((adv tot cur res) (%feat idwr-span-stream wiring-stats st)) ((swp prs) (full-rt-live-swap-pressure)))
                                                            (worker-collect-acceleration-json (full-rt-worker-ctx-c4-stack st) (full-rt-worker-ctx-trace-jit st) egov-opt adv tot cur res cb-opt swp prs (make-metal-tape-encoder prog) (atomic-box-ref nf-box) (full-rt-worker-ctx-spine-slab-ledger st) (topic-lifecycle-stats prog) (pre-wired-expert-slab-driver-for-prog prog) (%feat idwr-context-folding stats (full-rt-worker-ctx-emmu-org-gql st)) (full-rt-enabled-features) (full-rt-wave-session-stats prog) (full-rt-wave-session-dflash-stats prog) (full-rt-wave-session-stability-stats prog) (full-rt-worker-cold-trim-stats))))
                                                 (meta-len (u8vector-length meta-u8)))
                                            (%full-rt-rpc-step! "stream-done-reply" (lambda ()
                                              (%write-frame+payload! conn (%enc-frame +op-idwr-full-stream+ seq +stream-status-done+
                                                (list emitted-n (vector-ref tel-summary 1) (vector-ref tel-summary 2) (vector-ref tel-summary 3) (vector-ref tel-summary 4) (vector-ref tel-summary 5) rss-end 0 fr-code meta-len)) meta-u8 meta-len)
                                              (force-output conn)))
                                            (let ((pdrv-e2 (pre-wired-expert-slab-driver-for-prog prog)))
                                              (when (and pdrv-e2
                                                         (let ((stg-e2 (pre-wired-expert-slab-driver-staging pdrv-e2)))
                                                           (and (pre-wired-transient-staging? stg-e2)
                                                                (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg-e2)))))
                                                (let ((obk2 (ontology-intent-loader-for-prog prog)))
                                                  (when obk2
                                                    (ontology-session-surge-end-turn!
                                                      obk2 oeh-focals
                                                      demand-bps: (if think-val 9500 9000))))))
                                            (set! quiescent-job
                                              (vector rt prog slot slot-pid gguf turns-str pos-before
                                                      (atomic-fxbox-ref think-tok-cnt (memory-order relaxed))
                                                      (atomic-box-ref ans-pcs-rev)
                                                      my-kv-gen
                                                      (and think-val #t))))))))))))))))))
              (finally
                (%feat silence-warm leave-live-turn! %full-rt-silence-warm)
                (let ((rem-turns (release-turn-once!)))
                  (when (and quiescent-job (fx= rem-turns 0))
                    (full-rt-spawn-quiescent-post-turn!
                      st quiescent-job %full-rt-silence-warm %full-rt-active-turns %full-rt-kv-gen %full-rt-rpc-step!)))))))))))

;; Lightweight direct host for `moe-worker-main` handling all full-model Metal
;; chat / warm / No-Decode opcodes (`25..28`).
(def (make-full-rt-direct-host p-registry)
  ;; Eagerly force all POO slots before accepting concurrent worker TCP frames
  ;; (`object changed during slot computation` race guard under Silence Warm).
  (force-object
    (.o profile-registry: p-registry
        features:         FullRtWorkerFeatures.
        enabled-features: (full-rt-enabled-features)
        active-slot-box:  (make-atomic-box 0)
        swap-cnt-box:     (make-atomic-box 0)
        step-cnt-box:     (make-atomic-box 0)
        closing-box:      (make-atomic-box #f)
        full-rt-state:    (make-full-rt-worker-state))))

(def (full-rt-direct-host-close! host)
  (atomic-box-set! (.@ host closing-box) #t (memory-order release))
  (full-rt-worker-release-cold-trim!)
  (let ((st (.@ host full-rt-state)))
    (when st
      (let ((rt (full-rt-worker-ctx-rt st)))
        (when rt
          (let ((obk (ontology-intent-loader-for-prog (model-session-graph rt))))
            (when obk (ontology-session-surge-close! obk)))
          (full-rt-wave-session-release! (model-session-graph rt))))
      (full-rt-worker-close! st)))
  (atomic-box-set! (.@ host active-slot-box) 0))

(def (full-rt-direct-dispatch-frame! host conn req op seq) => :boolean
  (let ((st (.@ host full-rt-state)))
    (cond
      ((fx= op +op-idwr-full-prefill+)
       (full-rt-worker-handle-prefill! host st conn req seq void) #t)
      ((fx= op +op-idwr-full-step+)
       (full-rt-worker-handle-step! host st conn req seq) #t)
      ((fx= op +op-idwr-full-stream+)
       (full-rt-worker-handle-stream! host st conn req seq void) #t)
      ((fx= op +op-idwr-full-warm+)
       (full-rt-worker-handle-warm! host st conn req seq void) #t)
      ((fx= op +op-idwr-full-tier1-probe+)
       (full-rt-worker-handle-tier1-probe!
         host st conn req seq %full-rt-active-turns %full-rt-kv-gen
         (lambda () (and (atomic-box-ref (.@ host closing-box) (memory-order acquire)) #t)))
       #t)
      (else #f))))
