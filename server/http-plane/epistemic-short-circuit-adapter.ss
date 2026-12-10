;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
;;; Feature:   Sealed 5-Route OpenAI Post-Bandwidth Epistemic Short-Circuit Adapter
;;;            connecting live HTTP `/v1/chat/completions` and `/v1/completions`
;;;            requests to `PostBandwidthLiveServingPipeline.`, `FrontierGovernance`,
;;;            `ColdNoveltyServingRegime.` fast-bypass, zero-alloc wire framing,
;;;            and triple-epoch-captured L2-to-L0 probationary distillation.
;;;
;;; Strictly ZERO direct C/FFI imports.

(import :std/net/http/server
        :std/sync/atomic
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/slice-residency-governor
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-wire-codec
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-pipeline
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard)

(export
  epistemic-string-hash-unboxed
  epistemic-extract-cone-mask
  epistemic-extract-motif-id
  epistemic-extract-serving-regime
  epistemic-request-spec-complete?
  build-epistemic-short-circuit-openai-payload
  evaluate-epistemic-http-short-circuit-pipeline
  evaluate-epistemic-http-short-circuit
  evaluate-epistemic-http-short-circuit-u8
  evaluate-epistemic-http-short-circuit-into!
  observe-epistemic-l2-completion!
  register-epistemic-lane-b-observer!
  unregister-epistemic-lane-b-observer!
  make-epistemic-l2-distill-callback
  try-serve-epistemic-short-circuit!)

;; Unboxed 56-bit deterministic FNV-1a string hash for prompt/contract EVA keys.
(def (epistemic-string-hash-unboxed (s : :string)) => :fixnum
  (if (fx= (string-length s) 0)
    0
    (fxmax 1 (fnv32-string s +fnv32-offset+ #x00FFFFFFFFFFFFFF))))

;; Extract surgical 52-bit fact-cone mask from an OpenAI request JSON hash table:
;; combines optional `epistemic_cone_mask` integer and optional `fact_ids` list.
(def (epistemic-extract-cone-mask obj) => :fixnum
  (if (not (hash-table? obj))
    0
    (let* ((raw-m (json-get obj "epistemic_cone_mask"))
           (base  (if (and (fixnum? raw-m) (fx>= raw-m 0))
                    (fxand raw-m (fx- (fxarithmetic-shift-left 1 52) 1))
                    0))
           (fids  (json-get obj "fact_ids")))
      (if (not (list? fids))
        base
        (let lp ((xs fids) (acc base :- :fixnum)) => :fixnum
          (if (null? xs)
            acc
            (let ((fid (car xs)))
              (lp (cdr xs)
                  (if (and (string? fid) (fx> (string-length fid) 0))
                    (fxior acc (fact-id->cone-mask fid))
                    acc)))))))))

;; Extract optional frontier causal motif ID (`motif_id > 0`) from request JSON.
(def (epistemic-extract-motif-id obj) => :fixnum
  (if (not (hash-table? obj))
    0
    (let ((raw (json-get obj "motif_id")))
      (if (and (fixnum? raw) (fx> raw 0)) (:- raw :fixnum) 0))))

;; Detect explicit cold-novelty regime (`"epistemic_regime": "cold_novelty"`).
(def (%epistemic-cold-novelty-request? obj) => :boolean
  (and (hash-table? obj)
       (let ((reg (json-get obj "epistemic_regime")))
         (and (string? reg) (string=? reg "cold_novelty")))))

;; Select live `Std.Pipelines` serving regime prototype for 2-arg CLOS dispatch.
(def (epistemic-extract-serving-regime obj)
  (if (%epistemic-cold-novelty-request? obj)
    ColdNoveltyServingRegime.
    PostBandwidthServingRegime.))

;; Strict 0-ULP Determinism / SpecComplete + Output-Constraint Firewall:
;;   - `temperature <= 0.0` (greedy deterministic; never short-circuits stochastic sampling)
;;   - `n-choices == 1`
;;   - `not contaminated?`
;;   - `prompt-str` non-empty
;;   - explicit `epistemic_short_circuit` not `#f`
;;   - NO active `ban_substr` or `stop` sequence constraints (fail-closed to GPU)
;;   - explicit `enable_thinking` boolean (when provided) MUST match active serving policy
(def (%non-empty-stop-constraint? raw) => :boolean
  (cond
    ((string? raw) (fx> (string-length raw) 0))
    ((pair? raw)   #t)
    (else          #f)))

(def (epistemic-request-spec-complete? (prompt-str : :string)
                                       (temperature : :flonum)
                                       (n-choices : :fixnum)
                                       (contaminated? : :boolean)
                                       (obj #f)
                                       (active-thinking-opt 'any)) => :boolean
  (and (fx> (string-length prompt-str) 0)
       (fl<= temperature 0.0)
       (fx= n-choices 1)
       (not contaminated?)
       (or (not (hash-table? obj))
           (let ((ban  (json-get obj "ban_substr"))
                 (stp  (json-get obj "stop"))
                 (eth  (json-get obj "enable_thinking")))
             (and (not (and (hash-key? obj "epistemic_short_circuit")
                            (eq? (json-get obj "epistemic_short_circuit") #f)))
                  (not (and (string? ban) (fx> (string-length ban) 0)))
                  (not (%non-empty-stop-constraint? stp))
                  (or (not (hash-key? obj "enable_thinking"))
                      (not (boolean? eth))
                      (not (boolean? active-thinking-opt))
                      (eq? eth active-thinking-opt)))))))

;; Build a 100% OpenAI-compliant JSON completion response for an L0 short-circuit hit.
(def (build-epistemic-short-circuit-openai-payload (req-id : :string)
                                                   (model-name : :string)
                                                   (is-chat? : :boolean)
                                                   (answer-text : :string)
                                                   (meta-alist : :list))
  (let* ((al   (lambda (k d) (let ((p (assq k meta-alist))) (if p (cdr p) d))))
         (kont (hash ("post_bandwidth_short_circuit" #t)
                     ("tier" "l0-short-circuit")
                     ("gpu_invoked" #f)
                     ("dram_bytes_avoided"
                      (al 'dram-bytes-avoided (slice-residency-avoided-dram-bytes 0 0)))
                     ("tlb_slot" (al 'slot -1))
                     ("graduated" (al 'graduated #f))
                     ("world_epoch" (al 'world-epoch 1))
                     ("slab_generation" (al 'slab-generation 0))))
         (choice (if is-chat?
                   (hash ("index" 0)
                         ("message" (hash ("role" "assistant")
                                          ("content" answer-text)))
                         ("finish_reason" "stop"))
                   (hash ("index" 0)
                         ("text" answer-text)
                         ("finish_reason" "stop")))))
    (hash ("id" req-id)
          ("object" (if is-chat? "chat.completion" "text_completion"))
          ("created" (now-epoch-s))
          ("model" model-name)
          ("choices" (list choice))
          ("usage" (hash ("prompt_tokens" 0)
                         ("completion_tokens" 0)
                         ("total_tokens" 0)))
          ("kontinuum" kont))))

;; Live HTTP short-circuit evaluator routed directly through `PostBandwidthLiveServingPipeline.`
;; (`LiveConfigCoherencyGuardStage. -> LiveFrontierGovernanceStage. ->
;;   LiveGraduatedShortCircuitStage. -> LiveUmaAnchorAuditStage.`), honoring
;; `ColdNoveltyServingRegime.`, frontier motif refutation, and atomic shutdown.
;; Returns `(values hit? status payload-or-#f meta-alist outcome)`.
(def (evaluate-epistemic-http-short-circuit-pipeline (br : post-bandwidth-live-bridge)
                                                     (req-id : :string)
                                                     (model-name : :string)
                                                     (is-chat? : :boolean)
                                                     (prompt-str : :string)
                                                     contract-dig
                                                     (temperature : :flonum)
                                                     (n-choices : :fixnum)
                                                     (contaminated? : :boolean)
                                                     (obj #f))
  (let* ((lease    (post-bandwidth-live-bridge-lease-slab br))
         (act-th?  (coherent-lease-active-thinking? lease))
         (base-ok? (epistemic-request-spec-complete?
                     prompt-str temperature n-choices contaminated? #f))
         (spec-ok? (epistemic-request-spec-complete?
                     prompt-str temperature n-choices contaminated? obj act-th?))
         (_rec-cb  (when (and base-ok? (not spec-ok?))
                     (coherent-lease-record-constraint-block! lease)))
         (phash    (epistemic-string-hash-unboxed prompt-str))
         (chash    (if (and (string? contract-dig) (fx> (string-length contract-dig) 0))
                     (epistemic-string-hash-unboxed contract-dig)
                     0))
         (cmask    (epistemic-extract-cone-mask obj))
         (motif-id (epistemic-extract-motif-id obj))
         (regime   (epistemic-extract-serving-regime obj))
         (seal-ep  (if (hash-table? obj)
                     (let ((v (json-get obj "seal_world_epoch")))
                       (if (and (fixnum? v) (fx> v 0)) v 0))
                     0))
         (ctx      (list (cons 'bridge br)
                         (cons 'prompt-hash phash)
                         (cons 'ctx-hash chash)
                         (cons 'req-cone-mask cmask)
                         (cons 'spec-complete? spec-ok?)
                         (cons 'query prompt-str)
                         (cons 'seal-world-epoch seal-ep)
                         (cons 'motif-id motif-id)))
         (outcome  (run-post-bandwidth-live-pipeline! ctx regime))
         (ostatus  (pipeline-outcome-status outcome))
         (ostage   (pipeline-outcome-terminal-stage outcome))
         (oval     (pipeline-outcome-value outcome))
         (cur-wep  (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))))
    (cond
      ((and (eq? ostatus 'short-circuited) (list? oval))
       (let* ((al   (lambda (k d) (let ((p (assq k oval))) (if p (cdr p) d))))
              (ans  (al 'answer #f))
              (slot (al 'slot -1))
              (wep  (al 'epoch cur-wep))
              (gen  (al 'generation 0)))
         (if (string? ans)
           (let* ((avoided (slice-residency-avoided-dram-bytes 0 (string-length prompt-str)))
                  (meta `((slot . ,slot)
                          (graduated . #t)
                          (dram-bytes-avoided . ,avoided)
                          (world-epoch . ,wep)
                          (slab-generation . ,gen)
                          (pipeline-stage . ,ostage))))
             ;; RT-165: Zero-GPU L0 relief is ALWAYS admissible & credited to ResidencyWaveGuard.
             (residency-wave-guard-record-zero-gpu-save!)
             (.call (default-slice-residency-governor) record-l0-relief-hit!)
             (values #t 'l0-short-circuit
                     (build-epistemic-short-circuit-openai-payload
                       req-id model-name is-chat? ans meta)
                     meta outcome))
           (values #f 'l2-gpu-fallback #f `((status . l2-gpu-fallback) (world-epoch . ,wep)) outcome))))
      ((eq? ostatus 'rejected)
       (let ((st (cond
                   ((post-bandwidth-bridge-closed? br) 'bridge-closed)
                   ((eq? ostage 'live-frontier-governance-guard) 'frontier-refuted-blocked)
                   (else 'config-guard-rejected))))
         (values #f st #f `((status . ,st) (world-epoch . ,cur-wep) (pipeline-stage . ,ostage)) outcome)))
      (else
       (let* ((st  (or (and (list? oval) (let ((p (assq 'short-circuit-status oval))) (and p (cdr p))))
                       'l2-gpu-fallback))
              (wep (or (and (list? oval) (let ((p (assq 'world-epoch oval))) (and p (cdr p))))
                       cur-wep)))
         (values #f st #f `((status . ,st) (world-epoch . ,wep) (pipeline-stage . ,ostage)) outcome))))))

;; Pure socket-free evaluator for unit/integration tests and live HTTP handler.
;; Executes through `PostBandwidthLiveServingPipeline.` and returns
;; `(values hit? status payload-or-#f meta-alist)`.
(def (evaluate-epistemic-http-short-circuit (br : post-bandwidth-live-bridge)
                                            (req-id : :string)
                                            (model-name : :string)
                                            (is-chat? : :boolean)
                                            (prompt-str : :string)
                                            contract-dig
                                            (temperature : :flonum)
                                            (n-choices : :fixnum)
                                            (contaminated? : :boolean)
                                            (obj #f))
  (let-values (((hit? status payload meta _outcome)
                (evaluate-epistemic-http-short-circuit-pipeline
                  br req-id model-name is-chat? prompt-str contract-dig
                  temperature n-choices contaminated? obj)))
    (values hit? status payload meta)))

;; Zero-Hash-Alloc Direct OpenAI JSON/SSE Wire Evaluator.
;; Honors `ColdNoveltyServingRegime.` bypass, `motif_id` refutation, and atomic close.
;; Returns `(values hit? status wire-u8-or-#f slot world-epoch slab-gen)`.
(def (evaluate-epistemic-http-short-circuit-u8 (br : post-bandwidth-live-bridge)
                                               (req-id : :string)
                                               (model-name : :string)
                                               (is-chat? : :boolean)
                                               (stream? : :boolean)
                                               (prompt-str : :string)
                                               contract-dig
                                               (temperature : :flonum)
                                               (n-choices : :fixnum)
                                               (contaminated? : :boolean)
                                               (obj #f)
                                               (created-s-opt #f))
  (if (%epistemic-cold-novelty-request? obj)
    (values #f 'cold-novelty-bypass #f -1
            (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
            (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire)))
    (let* ((lease    (post-bandwidth-live-bridge-lease-slab br))
           (act-th?  (coherent-lease-active-thinking? lease))
           (base-ok? (epistemic-request-spec-complete?
                       prompt-str temperature n-choices contaminated? #f))
           (spec-ok? (epistemic-request-spec-complete?
                       prompt-str temperature n-choices contaminated? obj act-th?))
           (_rec-cb  (when (and base-ok? (not spec-ok?))
                       (coherent-lease-record-constraint-block! lease)))
           (phash    (epistemic-string-hash-unboxed prompt-str))
           (chash    (if (and (string? contract-dig) (fx> (string-length contract-dig) 0))
                       (epistemic-string-hash-unboxed contract-dig)
                       0))
           (cmask    (epistemic-extract-cone-mask obj))
           (motif-id (epistemic-extract-motif-id obj))
           (seal-ep  (if (hash-table? obj)
                       (let ((v (json-get obj "seal_world_epoch")))
                         (if (and (fixnum? v) (fx> v 0)) v 0))
                       0)))
      (let-values (((status ans slot wep gen)
                    (post-bandwidth-try-http-short-circuit-fast!
                      br phash chash cmask spec-ok? prompt-str seal-ep #f motif-id)))
        (if (and (eq? status 'l0-short-circuit) (string? ans))
          (let* ((cr (if (fixnum? created-s-opt) created-s-opt (now-epoch-s)))
                 (avoided (slice-residency-avoided-dram-bytes 0 (string-length prompt-str)))
                 (wire-u8 (if stream?
                            (encode-epistemic-short-circuit-sse-u8
                              req-id model-name is-chat? ans cr avoided slot #t wep gen)
                            (encode-epistemic-short-circuit-json-u8
                              req-id model-name is-chat? ans cr avoided slot #t wep gen))))
            (residency-wave-guard-record-zero-gpu-save!)
            (.call (default-slice-residency-governor) record-l0-relief-hit!)
            (values #t status wire-u8 slot wep gen))
          (values #f status #f -1 wep gen))))))

;; Zero-Allocation Single-Return Wire Evaluator into caller `still` scratch `dst-u8`
;; (`0` hash-tables, `0` alists, `0` `values`-tuples, `0` strings).
;; Honors `ColdNoveltyServingRegime.` bypass, `motif_id` refutation, and atomic close.
;; Returns exact byte count written (`> 0`) on L0 hit, `0` on miss, `-1` if `dst-u8` too small.
(def (evaluate-epistemic-http-short-circuit-into! (br : post-bandwidth-live-bridge)
                                                  (dst-u8 : :u8vector)
                                                  (req-id : :string)
                                                  (model-name : :string)
                                                  (is-chat? : :boolean)
                                                  (stream? : :boolean)
                                                  (prompt-str : :string)
                                                  contract-dig
                                                  (temperature : :flonum)
                                                  (n-choices : :fixnum)
                                                  (contaminated? : :boolean)
                                                  (created-s : :fixnum)
                                                  (obj #f)
                                                  (enqueue-tx? : :boolean := #f)) => :fixnum
  (if (%epistemic-cold-novelty-request? obj)
    0
    (let* ((lease    (post-bandwidth-live-bridge-lease-slab br))
           (act-th?  (coherent-lease-active-thinking? lease))
           (base-ok? (epistemic-request-spec-complete?
                       prompt-str temperature n-choices contaminated? #f))
           (spec-ok? (epistemic-request-spec-complete?
                       prompt-str temperature n-choices contaminated? obj act-th?))
           (_rec-cb  (when (and base-ok? (not spec-ok?))
                       (coherent-lease-record-constraint-block! lease)))
           (phash    (epistemic-string-hash-unboxed prompt-str))
           (chash    (if (and (string? contract-dig) (fx> (string-length contract-dig) 0))
                       (epistemic-string-hash-unboxed contract-dig)
                       0))
           (cmask    (epistemic-extract-cone-mask obj))
           (motif-id (epistemic-extract-motif-id obj))
           (seal-ep  (if (hash-table? obj)
                       (let ((v (json-get obj "seal_world_epoch")))
                         (if (and (fixnum? v) (fx> v 0)) v 0))
                       0))
           (ans      (post-bandwidth-try-http-short-circuit-val!
                       br phash chash cmask spec-ok? prompt-str seal-ep #f motif-id)))
      (if (not (string? ans))
        0
        (let* ((wep (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire)))
               (gen (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire)))
               (avoided (slice-residency-avoided-dram-bytes 0 (string-length prompt-str)))
               (n   (if stream?
                      (encode-epistemic-short-circuit-sse-into!
                        dst-u8 0 req-id model-name is-chat? ans created-s avoided 0 #t wep gen)
                      (encode-epistemic-short-circuit-json-into!
                        dst-u8 0 req-id model-name is-chat? ans created-s avoided 0 #t wep gen))))
          (residency-wave-guard-record-zero-gpu-save!)
          (.call (default-slice-residency-governor) record-l0-relief-hit!)
          (when (and enqueue-tx? (##fx> n 0))
            (still-byte-ring-try-enqueue-slice!
              (epistemic-serving-plane-tx-ring (post-bandwidth-live-bridge-serving-plane br))
              dst-u8 0 n (if stream? 2 1)))
          n)))))

;; Feed a verified deterministic L2 completion back into the live probationary distiller
;; with optional captured start triple-epoch `(start-world-epoch, start-policy-epoch,
;; start-rewind-epoch)` preventing TOCTOU cache poisoning across concurrent mutations.
(def (observe-epistemic-l2-completion! (br : post-bandwidth-live-bridge)
                                       (prompt-str : :string)
                                       contract-dig
                                       (temperature : :flonum)
                                       (n-choices : :fixnum)
                                       (contaminated? : :boolean)
                                       (answer-text : :string)
                                       (obj #f)
                                       (start-world-epoch : :fixnum := 0)
                                       (start-policy-epoch : :fixnum := 0)
                                       (start-rewind-epoch : :fixnum := 0))
  (let* ((lease    (post-bandwidth-live-bridge-lease-slab br))
         (act-th?  (coherent-lease-active-thinking? lease))
         (spec-ok? (epistemic-request-spec-complete?
                     prompt-str temperature n-choices contaminated? obj act-th?))
         (phash    (epistemic-string-hash-unboxed prompt-str))
         (chash    (if (and (string? contract-dig) (fx> (string-length contract-dig) 0))
                     (epistemic-string-hash-unboxed contract-dig)
                     0))
         (cmask    (epistemic-extract-cone-mask obj))
         (motif-id (epistemic-extract-motif-id obj)))
    (post-bandwidth-observe-l2-completion!
      br phash chash cmask answer-text spec-ok? 9001 9001
      start-world-epoch start-policy-epoch start-rewind-epoch motif-id)))

;; Thread-safe registry for non-blocking Lane-B online symbolic fast-weight observers
;; fed by verified deterministic HTTP completions with captured triple-epoch fencing.
;; RT-165: Lock-free SRFI-230 atomic-box publication eliminates unlocked box data race.
(def %epistemic-lane-b-observers-mu (make-mutex 'epistemic-lane-b-observers))
(def %epistemic-lane-b-observers    (make-atomic-box '()))

(def (register-epistemic-lane-b-observer! (id : :symbol) (fn : :procedure)) => :void
  (with-owned-mutex-wait %epistemic-lane-b-observers-mu
    (let ((cur (:- (atomic-box-ref %epistemic-lane-b-observers (memory-order acquire)) :list)))
      (atomic-box-set! %epistemic-lane-b-observers
                       (cons (cons id fn)
                             (filter (lambda (p) (not (eq? (car p) id))) cur))
                       (memory-order release))))
  (void))

(def (unregister-epistemic-lane-b-observer! (id : :symbol)) => :void
  (with-owned-mutex-wait %epistemic-lane-b-observers-mu
    (let ((cur (:- (atomic-box-ref %epistemic-lane-b-observers (memory-order acquire)) :list)))
      (atomic-box-set! %epistemic-lane-b-observers
                       (filter (lambda (p) (not (eq? (car p) id))) cur)
                       (memory-order release))))
  (void))

(def (%notify-epistemic-lane-b-observers! (prompt-str : :string)
                                          (final-text : :string)
                                          (cone-mask : :fixnum)
                                          (start-wep : :fixnum)
                                          (start-pep : :fixnum)
                                          (start-rep : :fixnum)
                                          obj) => :void
  ;; RT-165: Suppress non-essential Lane-B symbolic fast-weight allocation under
  ;; hard/critical residency pressure or breaker OPEN (L0 short-circuit stays 100% open).
  (let-values (((adm? plvl madm?) (slice-residency-live-state)))
    (if (not (slice-residency-distill-admissible? adm? plvl madm?))
      (.call (default-slice-residency-governor) record-distill-skip!)
      (let ((obs (:- (atomic-box-ref %epistemic-lane-b-observers (memory-order acquire)) :list)))
        (when (pair? obs)
          (for-each
            (lambda (p)
              (with-catch
                (lambda (_e) (void))
                (lambda () ((cdr p) prompt-str final-text cone-mask start-wep start-pep start-rep obj))))
            obs)))))
  (void))

;; Build a production L2 completion callback capturing `(start-world-epoch,
;; start-policy-epoch, start-rewind-epoch)` at request dispatch so mid-flight
;; fact mutations, semantic config reloads, or causal rewinds cannot poison L0
;; or online symbolic fast-weights.
(def (make-epistemic-l2-distill-callback (prompt-str : :string)
                                         contract-dig
                                         (temperature : :flonum)
                                         (n-choices : :fixnum)
                                         (contaminated? : :boolean)
                                         (obj #f)
                                         (br-opt #f))
  (let* ((br      (if (post-bandwidth-live-bridge? br-opt)
                    br-opt
                    (default-post-bandwidth-live-bridge)))
         (act-th? (coherent-lease-active-thinking? (post-bandwidth-live-bridge-lease-slab br))))
    (if (or (post-bandwidth-bridge-closed? br)
            (%epistemic-cold-novelty-request? obj)
            (not (epistemic-request-spec-complete? prompt-str temperature n-choices contaminated? obj act-th?)))
      #f
      (let ((cmask (fxmax 1 (epistemic-extract-cone-mask obj))))
        (let-values (((start-wep start-pep start-rep) (post-bandwidth-bridge-epochs br)))
          (lambda (reason final-text (tool-calls #f))
            (when (and (eq? reason 'stop)
                       (not (pair? tool-calls))
                       (string? final-text)
                       (fx> (string-length final-text) 0))
              (observe-epistemic-l2-completion!
                br prompt-str contract-dig temperature n-choices contaminated? final-text obj
                start-wep start-pep start-rep)
              (%notify-epistemic-lane-b-observers!
                prompt-str final-text cmask start-wep start-pep start-rep obj))
            (void)))))))

;; Live HTTP/SSE entrypoint invoked inside `kontinuum-serve.ss` BEFORE `submit-and-serve!`.
;; Uses zero-hash-alloc wire codec (`ResponseHandler-write!` 1-shot `u8vector`).
(def (try-serve-epistemic-short-circuit! (resp : ResponseHandler)
                                         (is-chat? : :boolean)
                                         (stream? : :boolean)
                                         (req-id : :string)
                                         (model-name : :string)
                                         (prompt-str : :string)
                                         contract-dig
                                         (temperature : :flonum)
                                         (n-choices : :fixnum)
                                         (contaminated? : :boolean)
                                         (obj #f)
                                         (br-opt #f)) => :boolean
  (let ((br (if (post-bandwidth-live-bridge? br-opt)
              br-opt
              (default-post-bandwidth-live-bridge))))
    (let-values (((hit? _status wire-u8 _slot _wep _gen)
                  (evaluate-epistemic-http-short-circuit-u8
                    br req-id model-name is-chat? stream? prompt-str contract-dig
                    temperature n-choices contaminated? obj)))
      (if (not hit?)
        #f
        (begin
          (if stream?
            (ResponseHandler-write! resp OK
              '(("Content-Type" . "text/event-stream")
                ("Cache-Control" . "no-cache"))
              wire-u8)
            (ResponseHandler-write! resp OK
              '(("Content-Type" . "application/json"))
              wire-u8))
          #t)))))
