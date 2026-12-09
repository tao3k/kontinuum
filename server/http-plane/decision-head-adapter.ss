;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed 5-Route OpenAI Live Profile-Driven DecisionHead Serving Adapter
;;; (`server/http-plane/decision-head-adapter.ss`, Ceilings XXXIII-XXXV).
;;; Strictly ZERO direct C/FFI imports; unified 3-tier L0/L1/L2 collapse,
;;; cross-plane bi-temporal fact fence, Wave-15 M29c epoch-validated prefix
;;; anchors, M19 `</think>` de-echo, and durable A/B L0 packstore hydration.

(import :std/net/http/server
        :std/time/timeout
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/qwen/module
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/reasoning/temporal-causality/decision-head
        :tao3k/kontinuum/reasoning/temporal-causality/decision-head-backend
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-wire-codec
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/http-plane/decision-collapse-coordinator
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-bridge
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools)

(export
  (struct-out live-decision-head-runtime)
  discover-decision-head-gguf-and-tok
  open-live-decision-head-runtime
  live-decision-head-runtime-shutdown!
  live-decision-head-runtime-telemetry
  default-live-decision-head-runtime
  set-default-live-decision-head-runtime!
  install-live-decision-head-runtime!
  shutdown-live-decision-head-runtime!
  live-decision-head-retract-facts!
  live-decision-head-reverify-facts!
  live-decision-head-commit-fact-change!
  try-encode-decision-head-l0-wire-into-ring!
  live-decision-head-persist-l0!
  live-decision-head-hydrate-l0!
  evaluate-live-decision-head-request!
  try-serve-decision-head-request!
  make-live-decision-head-http-mux
  start-live-decision-head-http-server!)

(def +dh-default-max-sessions+ 8)
(def +dh-think-end-tok-id+ 248069)

(def (%strip-slash p)
  (let ((n (string-length p)))
    (if (and (fx> n 1) (char=? (string-ref p (fx- n 1)) #\/))
      (substring p 0 (fx- n 1))
      p)))

;; Generic, zero-hardcode discovery of `<model-dir>` GGUF backbone and tokenizer.
;; Prefers `backbone-<dtype>.gguf`, then `backbone-q4_0.gguf`, then first `*.gguf`.
;; Prefers `<model-dir>/tokenizer/tokenizer.json`, then `<model-dir>/tokenizer.json`,
;; then `#f` (telling `open-model-session` to read embedded GGUF vocabulary).
(def (discover-decision-head-gguf-and-tok (model-dir : :string) (dtype-req : :string := "q4_0"))
  (if (or (fx= (string-length model-dir) 0) (not (file-exists? model-dir)))
    (values #f #f)
    (let* ((base (if (eq? (file-type model-dir) 'directory) (%strip-slash model-dir) #f)))
      (if (not base)
        (values (and (string-suffix? ".gguf" model-dir) model-dir) #f)
        (let* ((pref1 (string-append base "/backbone-" dtype-req ".gguf"))
               (pref2 (string-append base "/backbone-q4_0.gguf"))
               (gguf
                (cond
                 ((file-exists? pref1) pref1)
                 ((file-exists? pref2) pref2)
                 (else
                  (let lp ((fs (directory-files base)))
                    (cond
                     ((null? fs) #f)
                     ((string-suffix? ".gguf" (car fs))
                      (string-append base "/" (car fs)))
                     (else (lp (cdr fs))))))))
               (tok1 (string-append base "/tokenizer/tokenizer.json"))
               (tok2 (string-append base "/tokenizer.json"))
               (tok-path
                (cond
                 ((file-exists? tok1) tok1)
                 ((file-exists? tok2) tok2)
                 (else #f))))
          (values gguf tok-path))))))

(defstruct live-decision-head-runtime
  (model-dir model-name head sess device-mount mu
   max-sessions session-caches session-order
   req-count rejected-count evicted-count
   last-head-ms last-total-ms total-ms-sum weight-reloads
   collapse-slab last-proj-mode last-thinking-default
   observer-id l2-auto-escalated-count cross-plane-retracts
   packstore-hydrated-entries packstore-last-gen closed?)
  final: #t)

(def %default-dh-runtime (box #f))

(def (default-live-decision-head-runtime)
  (unbox %default-dh-runtime))

(def (set-default-live-decision-head-runtime! rt)
  (set-box! %default-dh-runtime rt)
  (void))

;; Mount any model directory's `DecisionHeadProfile.` onto Apple Silicon Metal UMA.
;; Returns `#f` cleanly if the directory has no decision head or no GGUF backbone.
(def (open-live-decision-head-runtime (model-dir : :string)
                                      (head-opt #f)
                                      (dtype-req : :string := "q4_0")
                                      (max-seq : :fixnum := 4096)
                                      (gdn-slots : :fixnum := 12)
                                      (max-sessions : :fixnum := +dh-default-max-sessions+)
                                      (gguf-override #f)
                                      (tok-override #f)
                                      (backend-profile #f))
  (let ((head (if (decision-head? head-opt) head-opt (decision-head-load-dir model-dir))))
    (if (not (decision-head? head))
      #f
      (let-values (((disc-gguf disc-tok) (discover-decision-head-gguf-and-tok model-dir dtype-req)))
        (let ((gguf (or gguf-override disc-gguf))
              (tokp (or tok-override disc-tok)))
          (if (not (and (string? gguf) (file-exists? gguf)))
            #f
            (let* ((sess  (open-model-session gguf max-seq tokp))
                   (_pool (model-session-attach-gdn-pool! sess (fxmax 4 (fxmin 32 gdn-slots))))
                   (mnt   (decision-head-mount-backend! head sess backend-profile))
                   (mname (path-strip-directory (%strip-slash model-dir)))
                   (mu    (make-mutex 'kont-live-dh-rt))
                   (dc    (epistemic-decision-collapse-create))
                   (obsid (gensym 'live-dh-obs))
                   (rt    (make-live-decision-head-runtime
                            model-dir mname head sess mnt mu
                            (fxmax 1 (fxmin 16 max-sessions))
                            (make-hash-table) '()
                            0 0 0 0.0 0.0 0.0 0 dc
                            (active-serve-fact-projection-mode 'dfa-constrained)
                            (active-serve-enable-thinking? #t)
                            obsid 0 0 0 0 #f)))
              (decision-collapse-attach-bridge-observer!
                obsid mu dc
                (lambda () (live-decision-head-runtime-closed? rt))
                (lambda (op)
                  (when (eq? op 'retract)
                    (set! (live-decision-head-runtime-cross-plane-retracts rt)
                          (fx+ (live-decision-head-runtime-cross-plane-retracts rt) 1)))))
              rt)))))))

;; Cleanly release all pinned per-session M15 prefix caches, drain Metal tickets,
;; and close the underlying `model-session` (`live_gdn_slots == 0`).
(def (live-decision-head-runtime-shutdown! rt)
  (when (live-decision-head-runtime? rt)
    (let ((mu (live-decision-head-runtime-mu rt)))
      (mutex-lock! mu)
      (unwind-protect
        (unless (live-decision-head-runtime-closed? rt)
          (set! (live-decision-head-runtime-closed? rt) #t)
          (decision-collapse-detach-bridge-observer! (live-decision-head-runtime-observer-id rt))
          (let ((ht (live-decision-head-runtime-session-caches rt)))
            (hash-for-each (lambda (_k c) (decision-head-prefix-cache-release! c)) ht)
            (hash-clear! ht))
          (set! (live-decision-head-runtime-session-order rt) '())
          (let ((sess (live-decision-head-runtime-sess rt)))
            (when sess
              (let ((pool (model-session-gdn-pool sess)))
                (when pool (gdn-pool-drain-tickets! pool)))
              (model-session-close! sess)
              (let ((dc (live-decision-head-runtime-collapse-slab rt)))
                (when (epistemic-decision-collapse? dc)
                  (epistemic-decision-collapse-reset! dc)))
              (causal-ir-shutdown-runtime! rt sess)
              (emmu-radix-session-reset! rt)
              (set! (live-decision-head-runtime-sess rt) #f))))
        (mutex-unlock! mu)))))

(def (%rt-aggregate-prefix-stats rt)
  (let ((hits 0) (promos 0) (saved 0))
    (hash-for-each
      (lambda (_k c)
        (let ((st (decision-head-prefix-cache-stats c)))
          (set! hits   (fx+ hits   (cdr (assq 'hits st))))
          (set! promos (fx+ promos (cdr (assq 'promotions st))))
          (set! saved  (fx+ saved  (cdr (assq 'tokens-saved st))))))
      (live-decision-head-runtime-session-caches rt))
    (values hits promos saved)))

(def (live-decision-head-runtime-telemetry rt)
  (if (not (live-decision-head-runtime? rt))
    (hash ("mounted" #f))
    (let ((mu (live-decision-head-runtime-mu rt)))
      (mutex-lock! mu)
      (unwind-protect
        (let* ((head   (live-decision-head-runtime-head rt))
               (sess   (live-decision-head-runtime-sess rt))
               (closed (live-decision-head-runtime-closed? rt))
               (info   (decision-head-info head))
               (hstats (decision-head-handoff-stats))
               (gstats (and (not closed) sess (gdn-pool-stats (model-session-gdn-pool sess))))
               (reqs   (live-decision-head-runtime-req-count rt))
               (ctel   (let ((dc (live-decision-head-runtime-collapse-slab rt)))
                         (and (epistemic-decision-collapse? dc)
                              (epistemic-decision-collapse-telemetry dc))))
               (ct-ref (lambda (k d) (if ctel (let ((p (assq k ctel))) (if p (cdr p) d)) d))))
          (let-values (((phits ppromos psaved) (%rt-aggregate-prefix-stats rt)))
            (hash ("mounted" (not closed))
                  ("head_kind" (symbol->string (cdr (assq 'head-kind info))))
                  ("head_profile_id" (symbol->string (cdr (assq 'head-profile-id info))))
                  ("backend" (symbol->string (cdr (assq 'backend info))))
                  ("device_mounted" (cdr (assq 'device-mounted? info)))
                  ("input_dim" (cdr (assq 'input-dim info))) ("set_dim" (cdr (assq 'set-dim info))) ("set_layers" (cdr (assq 'set-layers info)))
                  ("requests_served" reqs) ("rejected_bad_requests" (live-decision-head-runtime-rejected-count rt))
                  ("active_sessions" (length (live-decision-head-runtime-session-order rt)))
                  ("max_sessions" (live-decision-head-runtime-max-sessions rt)) ("evicted_sessions" (live-decision-head-runtime-evicted-count rt))
                  ("prefix_hits" phits) ("prefix_promotions" ppromos) ("prefix_tokens_saved" psaved)
                  ("zero_copy_handoffs" (cdr (assq 'zero-copy-handoffs hstats))) ("async_handoffs" (cdr (assq 'async-handoffs hstats)))
                  ("host_roundtrips" (cdr (assq 'host-roundtrips hstats))) ("lmhead_calls" (cdr (assq 'lmhead-vocab-calls hstats)))
                  ("opt_lcp_toks_saved" (cdr (assq 'opt-lcp-toks-saved hstats)))
                  ("live_gdn_slots" (if gstats (cdr (assq 'active-slots gstats)) 0))
                  ("live_slot_overwrites" (if gstats (cdr (assq 'live-slot-overwrites gstats)) 0))
                  ("async_restores" (if gstats (cdr (assq 'async-restores gstats)) 0)) ("async_blits" (if gstats (cdr (assq 'async-blits gstats)) 0))
                  ("l0_decision_hits" (ct-ref 'fast-hits 0)) ("l0_decision_misses" (ct-ref 'fast-misses 0))
                  ("l1_metal_evals" (ct-ref 'metal-evals 0)) ("l1_auto_seals" (ct-ref 'auto-seals 0))
                  ("l2_escalations" (ct-ref 'escalations 0)) ("l2_auto_escalated" (live-decision-head-runtime-l2-auto-escalated-count rt))
                  ("cross_plane_retracts" (live-decision-head-runtime-cross-plane-retracts rt))
                  ("packstore_hydrated_entries" (live-decision-head-runtime-packstore-hydrated-entries rt))
                  ("packstore_last_gen" (live-decision-head-runtime-packstore-last-gen rt))
                  ("surgical_retractions" (ct-ref 'surgical-retracts 0)) ("cone_blocks" (ct-ref 'cone-blocks 0)) ("policy_blocks" (ct-ref 'policy-blocks 0))
                  ("world_epoch" (ct-ref 'world-epoch 1)) ("policy_epoch" (ct-ref 'policy-epoch 1)) ("stale_serves" (ct-ref 'stale-serves 0))
                  ("fact_projection_mode" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)))
                  ("enable_thinking_default" (active-serve-enable-thinking? #t)) ("weight_reloads" (live-decision-head-runtime-weight-reloads rt))
                  ("last_head_gpu_ms" (live-decision-head-runtime-last-head-ms rt)) ("last_total_ms" (live-decision-head-runtime-last-total-ms rt))
                  ("avg_total_ms" (if (fx> reqs 0) (/ (live-decision-head-runtime-total-ms-sum rt) reqs) 0.0)))))
        (mutex-unlock! mu)))))

;; Startup helper for `kontinuum-serve.ss` (keeps `kontinuum-serve.ss` minimal).
(def (install-live-decision-head-runtime! (model-dir : :string)
                                          head-opt
                                          (dtype-req : :string := "q4_0")
                                          (max-seq : :fixnum := 4096))
  (let ((rt (with-catch
              (lambda (_e) #f)
              (lambda () (open-live-decision-head-runtime model-dir head-opt dtype-req max-seq)))))
    (set-default-live-decision-head-runtime! rt)
    (register-decision-head-telemetry-provider!
      (lambda () (live-decision-head-runtime-telemetry (default-live-decision-head-runtime))))
    rt))

(def (shutdown-live-decision-head-runtime!)
  (let ((rt (default-live-decision-head-runtime)))
    (when (live-decision-head-runtime? rt)
      (live-decision-head-runtime-shutdown! rt)
      (set-default-live-decision-head-runtime! #f))
    (void)))

;; Surgical bi-temporal fact retraction (`REQ-EDCYB-2`): invalidates ONLY L0
;; decision entries whose fact cone intersects `fact-labels`; preserves 100% of
;; disjoint-cone L0 entries at zero GPU cost.
;; Bi-temporal surgical fact operations execute directly on `dc`'s writer-only
;; `SpinLock` + SRFI-230 atomics without waiting behind a `486 ms` Metal GPU miss!
(def (live-decision-head-retract-facts! (rt : live-decision-head-runtime)
                                        (fact-labels : :list))
  (let* ((dc   (live-decision-head-runtime-collapse-slab rt))
         (mask (decision-collapse-fact-labels->cone-mask fact-labels)))
    (epistemic-decision-collapse-retract-facts! dc mask)))

(def (live-decision-head-reverify-facts! (rt : live-decision-head-runtime)
                                         (fact-labels : :list)
                                         (mutated? : :boolean := #f))
  (let* ((dc   (live-decision-head-runtime-collapse-slab rt))
         (mask (decision-collapse-fact-labels->cone-mask fact-labels)))
    (epistemic-decision-collapse-reverify-facts! dc mask mutated?)))

;; Wave-17 (Defect M34a): causal fact mutation / repair permanently tombstones
;; pre-mutation L0 slots via per-bit causal epochs while preserving disjoint cones.
(def (live-decision-head-commit-fact-change! (rt : live-decision-head-runtime) (fact-labels : :list))
  (epistemic-decision-collapse-commit-fact-change!
    (live-decision-head-runtime-collapse-slab rt)
    (decision-collapse-fact-labels->cone-mask fact-labels)))

;; Durable alternating A/B CRC32C PackStore commit & cold-start hydration (`REQ-UDEP-3`).
(def (live-decision-head-persist-l0! (rt : live-decision-head-runtime) (store-dir : :string))
  (let ((mu (live-decision-head-runtime-mu rt)))
    (mutex-lock! mu)
    (unwind-protect
      (let* ((dc    (live-decision-head-runtime-collapse-slab rt))
             (hkind (symbol->string (cdr (assq 'head-kind (decision-head-info (live-decision-head-runtime-head rt))))))
             (res   (decision-collapse-persist-l0-packstore! store-dir dc (live-decision-head-runtime-model-name rt) hkind)))
        (when (decision-packstore-commit-receipt-ok? res)
          (set! (live-decision-head-runtime-packstore-last-gen rt) (decision-packstore-commit-receipt-generation res)))
        res)
      (mutex-unlock! mu))))

(def (live-decision-head-hydrate-l0! (rt : live-decision-head-runtime) (store-dir : :string))
  (let ((mu (live-decision-head-runtime-mu rt)))
    (mutex-lock! mu)
    (unwind-protect
      (let* ((dc    (live-decision-head-runtime-collapse-slab rt))
             (hkind (symbol->string (cdr (assq 'head-kind (decision-head-info (live-decision-head-runtime-head rt))))))
             (res   (decision-collapse-hydrate-l0-packstore! store-dir dc (live-decision-head-runtime-model-name rt) hkind)))
        (when (decision-packstore-hydrate-receipt-ok? res)
          (set! (live-decision-head-runtime-packstore-hydrated-entries rt) (decision-packstore-hydrate-receipt-hydrated-count res))
          (set! (live-decision-head-runtime-packstore-last-gen rt) (decision-packstore-hydrate-receipt-generation res)))
        res)
      (mutex-unlock! mu))))

(def (%rt-sync-policy-epoch! rt)
  (let ((cur-proj (active-serve-fact-projection-mode 'dfa-constrained))
        (cur-thk  (active-serve-enable-thinking? #t))
        (dc       (live-decision-head-runtime-collapse-slab rt)))
    (when (or (not (eq? cur-proj (live-decision-head-runtime-last-proj-mode rt)))
              (not (eq? cur-thk  (live-decision-head-runtime-last-thinking-default rt))))
      (set! (live-decision-head-runtime-last-proj-mode rt) cur-proj)
      (set! (live-decision-head-runtime-last-thinking-default rt) cur-thk)
      (epistemic-decision-collapse-bump-policy-epoch! dc))))

;; Caller must hold `rt.mu`. Bounded LRU per-session M29 prefix cache (`REQ-LDHS-3`).
(def (%rt-acquire-session-cache-locked! rt sid reset?)
  (let* ((ht    (live-decision-head-runtime-session-caches rt))
         (ord   (live-decision-head-runtime-session-order rt))
         (cap   (live-decision-head-runtime-max-sessions rt))
         (exist (hash-get ht sid)))
    (cond
     (exist
      (when reset? (decision-head-prefix-cache-release! exist))
      (set! (live-decision-head-runtime-session-order rt)
            (cons sid (filter (lambda (x) (not (string=? x sid))) ord)))
      exist)
     (else
      (when (and (fx>= (length ord) cap) (pair? ord))
        (let* ((rev (reverse ord))
               (victim (car rev))
               (kept (reverse (cdr rev)))
               (vc (hash-get ht victim)))
          (when vc
            (decision-head-prefix-cache-release! vc)
            (hash-remove! ht victim))
          (set! (live-decision-head-runtime-session-order rt) kept)
          (set! (live-decision-head-runtime-evicted-count rt)
                (fx+ (live-decision-head-runtime-evicted-count rt) 1))))
      (let ((nc (decision-head-prefix-cache-new (live-decision-head-runtime-sess rt))))
        (hash-put! ht sid nc)
        (set! (live-decision-head-runtime-session-order rt)
              (cons sid (live-decision-head-runtime-session-order rt)))
        nc)))))

(def (%f64vec->list v)
  (let ((n (f64vector-length v)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons (f64vector-ref v i) acc))))))

(def (%extract-state-arg raw-st)
  (if (hash-table? raw-st)
    (cons (or (json-get raw-st "anchor") "")
          (or (json-get raw-st "delta") ""))
    raw-st))

(def (%build-l0-hit-openai-hash rt req-id model-name is-chat? hkind hinfo flabels sid
                                t-req0 l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
  (let* ((dt-ms   (* (- (now-s) t-req0) 1000.0))
         (win-lbl (and (list? flabels) (fx< l0-win (length flabels))
                       (list-ref flabels l0-win)))
         (dh-meta
          (hash ("tier" "l0-epistemic-decision-hit") ("gpu_invoked" #f) ("sealed_to_l0" #t) ("lockfree_tier_zero" #t)
                ("world_epoch" l0-wep) ("policy_epoch" l0-pol) ("cone_mask" l0-cone)
                ("head_kind" hkind) ("head_profile_id" (symbol->string (cdr (assq 'head-profile-id hinfo))))
                ("backend" (symbol->string (cdr (assq 'backend hinfo)))) ("device_mounted" (cdr (assq 'device-mounted? hinfo)))
                ("winner_index" l0-win) ("winner_probability" l0-p) ("winner_label" (or win-lbl l0-txt))
                ("logits" (if (f64vector? l0-lvec) (%f64vec->list l0-lvec) '()))
                ("head_gpu_ms" 0.0) ("total_ms" dt-ms) ("zero_copy_handoffs" 0) ("host_roundtrips" 0) ("lmhead_calls" 0)
                ("session_id" (or sid ""))
                ("fact_projection_mode" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)))))
         (choice (if is-chat?
                   (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" l0-txt))) ("finish_reason" "stop"))
                   (hash ("index" 0) ("text" l0-txt) ("finish_reason" "stop")))))
    (set! (live-decision-head-runtime-req-count rt) (fx+ (live-decision-head-runtime-req-count rt) 1))
    (set! (live-decision-head-runtime-last-head-ms rt) 0.0)
    (set! (live-decision-head-runtime-last-total-ms rt) dt-ms)
    (set! (live-decision-head-runtime-total-ms-sum rt) (+ (live-decision-head-runtime-total-ms-sum rt) dt-ms))
    (hash ("id" req-id) ("object" (if is-chat? "chat.completion" "text_completion")) ("created" (now-epoch-s))
          ("model" model-name) ("choices" (list choice))
          ("usage" (hash ("prompt_tokens" 0) ("completion_tokens" 0) ("total_tokens" 0)))
          ("kontinuum" (hash ("decision_head" dh-meta))))))

(def (%parse-dreq-fields dreq req-session-id)
  (let* ((state-a  (%extract-state-arg (json-get dreq "state")))
         (anchor-s (if (pair? state-a) (car state-a) state-a))
         (delta-s  (if (pair? state-a) (cdr state-a) ""))
         (question (json-get dreq "question"))
         (options  (json-get dreq "options"))
         (flabels  (json-get dreq "fact_labels"))
         (fids     (or (json-get dreq "fact_ids") flabels))
         (cone-msk (decision-collapse-fact-labels->cone-mask fids))
         (min-conf (let ((v (json-get dreq "min_confidence")))
                     (if (real? v) (exact->inexact v) 0.0)))
         (seal-thr (let ((v (json-get dreq "seal_threshold")))
                     (and (real? v) (exact->inexact v))))
         (bypass?  (eq? (json-get dreq "bypass_l0") #t))
         (sid-raw  (or (json-get dreq "session_id") req-session-id))
         (sid      (and (string? sid-raw) (fx> (string-length sid-raw) 0) sid-raw))
         (reset?   (eq? (json-get dreq "reset_prefix") #t)))
    (values state-a anchor-s delta-s question options flabels cone-msk
            min-conf seal-thr bypass? sid reset?)))

;; Wave-17 (Defects M34b/M34c/M34d): 100% Lock-Free Tier-Zero Staged Wire Ring
;; Fast Path — executes completely outside `rt.mu` and encodes directly into a
;; preallocated SRFI-230 `still-wire-ring` slot with `0` hash-table allocations!
;; Returns `(values hit? u8buf byte-len)`.
(def (try-encode-decision-head-l0-wire-into-ring! (rt : live-decision-head-runtime)
                                                  (req-id : :string)
                                                  (model-name : :string)
                                                  (is-chat? : :boolean)
                                                  (dreq :~ hash-table?)
                                                  (req-session-id #f)
                                                  (ring default-decision-hit-wire-ring))
  (if (live-decision-head-runtime-closed? rt)
    (values #f #f -1)
    (begin
      (%rt-sync-policy-epoch! rt)
      (let* ((head     (live-decision-head-runtime-head rt))
             (dc       (live-decision-head-runtime-collapse-slab rt))
             (hinfo    (decision-head-info head))
             (hkind    (symbol->string (cdr (assq 'head-kind hinfo))))
             (hprof    (symbol->string (cdr (assq 'head-profile-id hinfo))))
             (mounted? (and (cdr (assq 'device-mounted? hinfo)) #t)))
        (let-values (((_state-a anchor-s delta-s question options flabels cone-msk
                       min-conf _seal-thr bypass? sid _reset?)
                      (%parse-dreq-fields dreq req-session-id)))
          (if bypass?
            (values #f #f -1)
            (let* ((pol-ep (epistemic-decision-collapse-policy-epoch dc))
                   (ckey   (decision-collapse-canonical-key
                             anchor-s delta-s question options model-name hkind pol-ep)))
              (let-values (((l0-hit? _l0-st l0-win l0-p l0-txt _l0-lvec l0-cone l0-wep l0-pol)
                            (epistemic-decision-collapse-lookup! dc ckey min-conf #f cone-msk)))
                (if (not l0-hit?)
                  (values #f #f -1)
                  (let* ((win-lbl (or (and (list? flabels) (fx< l0-win (length flabels))
                                           (list-ref flabels l0-win))
                                      l0-txt))
                         (prob-bp (fxmax 0 (fxmin 10000 (inexact->exact (flround (fl* l0-p 10000.0))))))
                         (pmode   (symbol->string (active-serve-fact-projection-mode 'dfa-constrained))))
                    (let-values (((buf len)
                                  (encode-decision-hit-json-into-ring!
                                    ring is-chat? req-id model-name l0-txt (now-epoch-s)
                                    l0-wep l0-pol l0-cone hkind hprof mounted?
                                    l0-win prob-bp win-lbl (or sid "") pmode)))
                      (if (fx>= len 0)
                        (values #t buf len)
                        (values #f #f -1)))))))))))))

;; Pure socket-free live evaluator on real Metal GPU (usable from both HTTP handler
;; and direct unit/integration tests). Returns OpenAI JSON payload hash table.
;; Wave-17 (M34b/M34c): Tier-Zero L0 executes 100% LOCK-FREE OUTSIDE `rt.mu`
;; with exact `cone-msk` symmetry — NEVER waiting behind a `486 ms` Metal miss!
(def (evaluate-live-decision-head-request! (rt : live-decision-head-runtime)
                                           (req-id : :string)
                                           (model-name : :string)
                                           (is-chat? : :boolean)
                                           (dreq :~ hash-table?)
                                           (req-session-id #f)
                                           (sse-writer #f))
  (when (live-decision-head-runtime-closed? rt)
    (error "live-decision-head-runtime is shut down"))
  (%rt-sync-policy-epoch! rt)
  (let* ((t-req0 (now-s))
         (head   (live-decision-head-runtime-head rt))
         (sess   (live-decision-head-runtime-sess rt))
         (dc     (live-decision-head-runtime-collapse-slab rt))
         (hinfo  (decision-head-info head))
         (hkind  (symbol->string (cdr (assq 'head-kind hinfo)))))
    (let-values (((state-a anchor-s delta-s question options flabels cone-msk
                   min-conf seal-thr bypass? sid reset?)
                  (%parse-dreq-fields dreq req-session-id)))
      (let* ((pol-ep (epistemic-decision-collapse-policy-epoch dc))
             (ckey   (decision-collapse-canonical-key
                       anchor-s delta-s question options model-name hkind pol-ep)))
        ;; Tier-0: 100% LOCK-FREE O(1) Bi-Temporal Seqlock Slab OUTSIDE `rt.mu`!
        (let-values (((l0-hit? _l0-st l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
                      (if bypass?
                        (values #f 'bypass -1 0.0 "" #f 0 0 0)
                        (epistemic-decision-collapse-lookup! dc ckey min-conf #f cone-msk))))
          (if l0-hit?
            (%build-l0-hit-openai-hash rt req-id model-name is-chat? hkind hinfo flabels sid
                                       t-req0 l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
            ;; Tier-1/2: Acquire `rt.mu` ONLY on L0 miss/bypass for exclusive device access!
            (let ((mu (live-decision-head-runtime-mu rt)))
              (mutex-lock! mu)
              (unwind-protect
                (begin
                  (when (live-decision-head-runtime-closed? rt)
                    (error "live-decision-head-runtime is shut down"))
                  (%rt-sync-policy-epoch! rt)
                  (let* ((pol-ep2 (epistemic-decision-collapse-policy-epoch dc))
                         (ckey2   (if (fx= pol-ep2 pol-ep) ckey
                                    (decision-collapse-canonical-key
                                      anchor-s delta-s question options model-name hkind pol-ep2))))
                    (let-values (((l0-hit2? _st2 l0-win2 l0-p2 l0-txt2 l0-lvec2 l0-cone2 l0-wep2 l0-pol2)
                                  (if bypass?
                                    (values #f 'bypass -1 0.0 "" #f 0 0 0)
                                    (epistemic-decision-collapse-lookup! dc ckey2 min-conf #f cone-msk))))
                      (if l0-hit2?
                        (%build-l0-hit-openai-hash rt req-id model-name is-chat? hkind hinfo flabels sid
                                                   t-req0 l0-win2 l0-p2 l0-txt2 l0-lvec2 l0-cone2 l0-wep2 l0-pol2)
                        (let* ((pcache   (and sid (%rt-acquire-session-cache-locked! rt sid reset?)))
                               (eval-wep (epistemic-decision-collapse-world-epoch dc))
                               (eval-pol pol-ep2)
                               (h0       (decision-head-handoff-stats))
                               (zc0      (cdr (assq 'zero-copy-handoffs h0)))
                               (hr0      (cdr (assq 'host-roundtrips h0)))
                               (lm0      (cdr (assq 'lmhead-vocab-calls h0))))
                          (let-values (((best-idx probs logits head-ms total-ms)
                                        (decision-head-score-session!
                                          head sess state-a question options pcache eval-wep eval-pol)))
                            (epistemic-decision-collapse-record-eval! dc)
                            (set! (live-decision-head-runtime-req-count rt)
                                  (fx+ (live-decision-head-runtime-req-count rt) 1))
                            (let* ((win-opt  (list-ref options best-idx))
                                   (win-p    (f64vector-ref probs best-idx))
                                   (escal?   (and (> min-conf 0.0) (< win-p min-conf)))
                                   (auto-e?  (and escal? (eq? (json-get dreq "auto_escalate") #t)))
                                   (_esc     (when escal? (epistemic-decision-collapse-record-escalation! dc)))
                                   (sealed?  (and (not escal?)
                                                  (epistemic-decision-collapse-seal!
                                                    dc ckey2 cone-msk eval-wep eval-pol
                                                    best-idx win-p win-opt logits #f seal-thr)))
                                   (emt-raw  (json-get dreq "escalation_max_tokens"))
                                   (e-max    (if (and (integer? emt-raw) (fx> emt-raw 0)) emt-raw +DCC-DEFAULT-ESCALATION-MAX-TOKENS+))
                                   (e-prompt (json-get dreq "escalation_prompt"))
                                   (ethk-raw (json-get dreq "enable_thinking"))
                                   (e-thk?   (if (boolean? ethk-raw) ethk-raw (active-serve-enable-thinking? #t))))
                              (let-values (((out-txt l2-ptoks l2-saved l2-gen l2-ms)
                                            (if auto-e?
                                              (begin
                                                (set! (live-decision-head-runtime-l2-auto-escalated-count rt)
                                                      (fx+ (live-decision-head-runtime-l2-auto-escalated-count rt) 1))
                                                (decision-collapse-run-l2-escalation-locked!
                                                  sess pcache state-a question options win-opt win-p
                                                  eval-wep eval-pol e-thk? e-max e-prompt
                                                  sse-writer req-id model-name is-chat?))
                                              (values win-opt 0 0 0 0.0))))
                                (let* ((tot-ms  (+ total-ms l2-ms))
                                       (tier-s  (cond (auto-e? "l2-autoregressive-escalated")
                                                      (escal?  "l2-escalate")
                                                      (else    "l1-metal-decision-head")))
                                       (win-lbl (and (list? flabels) (fx< best-idx (length flabels)) (list-ref flabels best-idx)))
                                       (h1      (decision-head-handoff-stats))
                                       (pstats  (and pcache (decision-head-prefix-cache-stats pcache)))
                                       (dh-meta
                                        (hash ("tier" tier-s) ("gpu_invoked" #t) ("sealed_to_l0" sealed?)
                                              ("l2_escalated" auto-e?) ("l2_streamed" (and auto-e? (if sse-writer #t #f)))
                                              ("l2_prompt_tokens" l2-ptoks) ("l2_prefix_tokens_saved" l2-saved)
                                              ("l2_completion_tokens" l2-gen) ("l2_decode_ms" l2-ms)
                                              ("world_epoch" eval-wep) ("policy_epoch" eval-pol) ("cone_mask" cone-msk)
                                              ("head_kind" hkind)
                                              ("head_profile_id" (symbol->string (cdr (assq 'head-profile-id hinfo))))
                                              ("backend" (symbol->string (cdr (assq 'backend hinfo))))
                                              ("device_mounted" (cdr (assq 'device-mounted? hinfo)))
                                              ("winner_index" best-idx) ("winner_probability" win-p) ("winner_label" (or win-lbl win-opt))
                                              ("probabilities" (%f64vec->list probs)) ("logits" (%f64vec->list logits))
                                              ("head_gpu_ms" head-ms) ("total_ms" tot-ms)
                                              ("zero_copy_handoffs" (fx- (cdr (assq 'zero-copy-handoffs h1)) zc0))
                                              ("host_roundtrips" (fx- (cdr (assq 'host-roundtrips h1)) hr0))
                                              ("lmhead_calls" (fx- (cdr (assq 'lmhead-vocab-calls h1)) lm0))
                                              ("session_id" (or sid ""))
                                              ("prefix_hits" (if pstats (cdr (assq 'hits pstats)) 0))
                                              ("prefix_promotions" (if pstats (cdr (assq 'promotions pstats)) 0))
                                              ("prefix_tokens_saved" (if pstats (cdr (assq 'tokens-saved pstats)) 0))
                                              ("fact_projection_mode" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)))))
                                       (choice
                                        (if is-chat?
                                          (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" out-txt))) ("finish_reason" "stop"))
                                          (hash ("index" 0) ("text" out-txt) ("finish_reason" "stop")))))
                                  (set! (live-decision-head-runtime-last-head-ms rt) head-ms)
                                  (set! (live-decision-head-runtime-last-total-ms rt) tot-ms)
                                  (set! (live-decision-head-runtime-total-ms-sum rt)
                                        (+ (live-decision-head-runtime-total-ms-sum rt) tot-ms))
                                  (hash ("id" req-id) ("object" (if is-chat? "chat.completion" "text_completion"))
                                        ("created" (now-epoch-s)) ("model" model-name) ("choices" (list choice))
                                        ("usage" (hash ("prompt_tokens" l2-ptoks) ("completion_tokens" l2-gen) ("total_tokens" (fx+ l2-ptoks l2-gen))))
                                        ("kontinuum" (hash ("decision_head" dh-meta)))))))))))))
                (mutex-unlock! mu)))))))))

;; Live HTTP/SSE entrypoint invoked inside `kontinuum-serve.ss` `handle-generate`.
;; Returns `#t` when handled (including fail-closed HTTP 400 when unmounted),
;; or `#f` immediately when `decision_request` is absent (zero overhead!).
(def (try-serve-decision-head-request! (resp : ResponseHandler)
                                       (is-chat? : :boolean)
                                       (stream? : :boolean)
                                       (req-id : :string)
                                       (model-name : :string)
                                       obj
                                       (req-session-id #f)
                                       (rt-opt #f)) => :boolean
  (let ((dreq (and (hash-table? obj) (json-get obj "decision_request"))))
    (if (not (hash-table? dreq))
      #f
      (let ((rt (if (live-decision-head-runtime? rt-opt)
                  rt-opt
                  (default-live-decision-head-runtime))))
        (if (or (not (live-decision-head-runtime? rt))
                (live-decision-head-runtime-closed? rt))
          (begin
            (write-openai-error! resp Bad-Request
              "No DecisionHead is mounted for the active model profile"
              "invalid_request_error"
              "decision_head_not_mounted")
            #t)
          (let* ((writer  (and stream? (begin-sse-stream! resp)))
                 (payload (evaluate-live-decision-head-request!
                            rt req-id model-name is-chat? dreq req-session-id writer)))
            (if writer
              (let* ((kont    (json-get payload "kontinuum"))
                     (dh-m    (and (hash-table? kont) (json-get kont "decision_head")))
                     (streamed? (and (hash-table? dh-m) (eq? (json-get dh-m "l2_streamed") #t)))
                     (usage   (json-get payload "usage")))
                (unless streamed?
                  (let* ((choices (json-get payload "choices"))
                         (c0      (and (pair? choices) (car choices)))
                         (text    (if is-chat?
                                    (or (and (hash-table? c0)
                                             (hash-table? (json-get c0 "message"))
                                             (json-get (json-get c0 "message") "content"))
                                        "")
                                    (or (and (hash-table? c0) (json-get c0 "text")) ""))))
                    (write-sse-chunk! writer req-id text model-name 0 is-chat?)))
                (write-sse-meta-chunk! writer req-id 'stop kont model-name usage 0 is-chat?)
                (write-sse-done! writer))
              (write-json-response! resp OK payload))
            #t))))))

;; ============================================================================
;; Sealed 5-Route OpenAI Live HTTP Server over `live-decision-head-runtime`
;; (supports BOTH `decision_request` scoring AND M29 prefix-continued chat
;; generation with M19 `</think>` de-echo + `.data/config/interface.ss` reload!)
;; ============================================================================

(def (%messages->wire msgs)
  (apply string-append
         (map (lambda (m)
                (let ((r (or (and (hash-table? m) (json-get m "role")) "user"))
                      (c (or (and (hash-table? m) (json-get m "content")) "")))
                  (string-append "\x01;" r "\x02;" c)))
              msgs)))

(def (%rt-generate-chat! rt req-id model-name is-chat? stream? resp obj)
  (let ((mu (live-decision-head-runtime-mu rt)))
    (mutex-lock! mu)
    (unwind-protect
      (let* ((sess (live-decision-head-runtime-sess rt))
             (msgs (json-get obj "messages"))
             (et-raw (json-get obj "enable_thinking"))
             (enable-thinking? (if (boolean? et-raw) et-raw (active-serve-enable-thinking? #t)))
             (mt-raw (or (json-get obj "max_completion_tokens") (json-get obj "max_tokens")))
             (max-toks (if (and (real? mt-raw) (> mt-raw 0)) (inexact->exact (floor mt-raw)) 48))
             (sid-raw (json-get obj "session_id"))
             (pcache  (and (string? sid-raw) (hash-get (live-decision-head-runtime-session-caches rt) sid-raw)))
             (dc      (live-decision-head-runtime-collapse-slab rt))
             (ep-chat? (and (not pcache) (eq? (json-get obj "epistemic_chat") #t) (list? msgs))))
        (def (emit-reply! writer text ptoks n-gen pfx-saved pfx-hit? frame zero-gpu?)
          (let* ((led  (and (certified-temporal-frame? frame) (certified-temporal-frame-ledger frame)))
                 (rc   (emmu-radix-session-for-runtime rt sess 4))
                 (kont (hash ("decision_head_session" (or sid-raw "")) ("enable_thinking" enable-thinking?)
                             ("m19_deecho_active" #t) ("mt_prefix_saved_tokens" pfx-saved) ("mt_prefix_hit" pfx-hit?)
                             ("zero_gpu_short_circuit" zero-gpu?) ("emmu_rebases" (emmu-radix-session-cache-rebases rc))
                             ("temporal_frame" (and (certified-temporal-frame? frame) (certified-temporal-frame-telemetry-hash frame)))
                             ("epistemic_ledger" (and (context-ledger-state? led) (context-ledger-telemetry-hash led)))))
                 (usage (hash ("prompt_tokens" ptoks) ("completion_tokens" n-gen) ("total_tokens" (fx+ ptoks n-gen)))))
            (if writer
              (begin (write-sse-meta-chunk! writer req-id 'stop kont model-name usage 0 is-chat?) (write-sse-done! writer))
              (let ((choice (if is-chat?
                              (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" text))) ("finish_reason" "stop"))
                              (hash ("index" 0) ("text" text) ("finish_reason" "stop")))))
                (write-json-response! resp OK
                  (hash ("id" req-id) ("object" (if is-chat? "chat.completion" "text_completion"))
                        ("created" (now-epoch-s)) ("model" model-name) ("choices" (list choice))
                        ("usage" usage) ("kontinuum" kont)))))))
        (let-values (((frame aug-msgs base-msgs) (if ep-chat? (context-ledger-prepare-frame msgs) (values #f msgs msgs))))
          (if (and (eq? (json-get obj "fast_audit_cnl") #t) (certified-temporal-frame? frame)
                   (eq? (certified-temporal-frame-speech-act frame) 'read-audit)
                   (string? (certified-temporal-frame-zero-gpu-audit-cnl frame)))
            (let* ((cnl (certified-temporal-frame-zero-gpu-audit-cnl frame))
                   (writer (and stream? (begin-sse-stream! resp))))
              (when writer (write-sse-chunk! writer req-id cnl model-name 0 is-chat?))
              (emit-reply! writer cnl 0 0 0 #f frame #t))
            (let-values (((ptoks pfx-saved pfx-hit?)
                          (cond
                            (pcache
                             (let ((wire (if (list? msgs) (%messages->wire msgs) (string-append "\x01;user\x02;" (or (json-get obj "prompt") "Hello")))))
                               (let-values (((tot sv) (decision-head-prefix-cache-continue-chat! pcache wire enable-thinking? (epistemic-decision-collapse-world-epoch dc) (epistemic-decision-collapse-policy-epoch dc))))
                                 (values tot sv (fx> sv 0)))))
                            (ep-chat?
                             (let* ((base-pids (model-session-encode-chat-tokens sess (%messages->wire base-msgs) #t))
                                    (aug-pids  (model-session-encode-chat-tokens sess (%messages->wire aug-msgs) enable-thinking?))
                                    (safe-anc  (fxmin (emmu-radix-lcp-len base-pids aug-pids) (fxmax 0 (fx- (length aug-pids) (if enable-thinking? 1 5))))))
                               (emmu-radix-session-continue! rt sess aug-pids safe-anc (certified-temporal-frame-rebase-recommended? frame))))
                            (else
                             (let* ((wire (if (list? msgs) (%messages->wire msgs) (string-append "\x01;user\x02;" (or (json-get obj "prompt") "Hello"))))
                                    (pids (model-session-encode-chat-tokens sess wire enable-thinking?)))
                               (emmu-radix-session-continue! rt sess pids (fxmax 0 (fx- (length pids) (if enable-thinking? 1 5)))))))))
            (let ((out-u8 (make-u8vector 256 0)) (meta4 (make-u32vector 4 0))
                  (writer (and stream? (begin-sse-stream! resp))) (parts '()) (n-gen 0))
              (let-values (((m19-step! m19-flush! _m19-st) (make-sse-m19-deecho-filter (not enable-thinking?))))
                (let lp ((step 0))
                  (when (fx< step max-toks)
                    (let ((plen (model-session-next-piece! sess 0.0 (fx+ 100 step) out-u8 meta4)))
                      (when (and (fx>= plen 0) (fx= (u32vector-ref meta4 1) 0))
                        (let ((clean (m19-step! (if (fx> plen 0) (utf8->string (subu8vector out-u8 0 plen)) ""))))
                          (set! n-gen (fx+ n-gen 1))
                          (when (fx> (string-length clean) 0)
                            (set! parts (cons clean parts))
                            (when writer (write-sse-chunk! writer req-id clean model-name 0 is-chat?))))
                        (lp (fx+ step 1))))))
                (let ((tail (m19-flush!)))
                  (when (fx> (string-length tail) 0)
                    (set! parts (cons tail parts))
                    (when writer (write-sse-chunk! writer req-id tail model-name 0 is-chat?))))
                (emit-reply! writer (apply string-append (reverse parts)) ptoks n-gen pfx-saved pfx-hit? frame #f)))))))
      (mutex-unlock! mu))))

(def (make-live-decision-head-http-mux (rt : live-decision-head-runtime)) => ServerMux
  (let ((seq (make-atomic-fxbox 0))
        (mname (live-decision-head-runtime-model-name rt)))
    (def (handle-health (_req : Request) (resp : ResponseHandler))
      (poll-serve-dynamic-config-throttled!)
      (write-json-response! resp OK
        (hash ("status" "ok")
              ("model" mname)
              ("admitted_routes" 5)
              ("decision_head" (live-decision-head-runtime-telemetry rt)))))
    (def (handle-models (_req : Request) (resp : ResponseHandler))
      ;; Wave-16 (`ADR-0203`): Zero hash-table allocation staged `Std.Codec` `/v1/models`!
      (ResponseHandler-write! resp OK '(("Content-Type" . "application/json"))
                              (encode-openai-model-list-json-u8 mname (now-epoch-s) "kontinuum")))
    (def (handle-metrics (_req : Request) (resp : ResponseHandler))
      (poll-serve-dynamic-config-throttled!)
      (write-json-response! resp OK
        (hash ("model" mname)
              ("decision_head" (live-decision-head-runtime-telemetry rt)))))
    (def (handle-gen (is-chat? : :boolean))
      (lambda ((req : Request) (resp : ResponseHandler))
        (poll-serve-dynamic-config-throttled!)
        (let* ((obj (read-request-json req))
               (err (validate-canonical-generate-request obj)))
          (if err
            (begin
              (let ((mu (live-decision-head-runtime-mu rt)))
                (mutex-lock! mu)
                (set! (live-decision-head-runtime-rejected-count rt)
                      (fx+ (live-decision-head-runtime-rejected-count rt) 1))
                (mutex-unlock! mu))
              (write-openai-error! resp Bad-Request err "invalid_request_error" "canonical_entrypoint_contract_violation"))
            (let* ((n       (atomic-fxbox-fetch-add! seq 1 (memory-order relaxed)))
                   (req-id  (string-append "kont-dh-" (number->string n)))
                   (stream? (eq? (json-get obj "stream") #t))
                   (sid     (json-get obj "session_id")))
              (unless (or (try-serve-causal-ir-request!
                            resp is-chat? stream? req-id mname obj rt
                            live-decision-head-runtime-head
                            live-decision-head-runtime-sess
                            live-decision-head-runtime-mu)
                          (try-serve-decision-head-request! resp is-chat? stream? req-id mname obj sid rt))
                (%rt-generate-chat! rt req-id mname is-chat? stream? resp obj)))))))
    (new-static-mux
      path: (assert-admitted-server-route! "/health") (new-closure-handler handle-health)
      path: (assert-admitted-server-route! "/v1/models") (new-closure-handler handle-models)
      path: (assert-admitted-server-route! "/metrics") (new-closure-handler handle-metrics)
      path: (assert-admitted-server-route! "/v1/chat/completions") (new-closure-handler (handle-gen #t))
      path: (assert-admitted-server-route! "/v1/completions") (new-closure-handler (handle-gen #f)))))

;; Start a real `:std/net/http/server` bound to `127.0.0.1:<port>` on the sealed 5 routes.
;; Returns `(values httpd rt)` so callers can run real HTTP/SSE clients and cleanly stop it.
(def (start-live-decision-head-http-server! (model-dir : :string)
                                            (port-num : :fixnum)
                                            (dtype-req : :string := "q4_0")
                                            (max-seq : :fixnum := 4096))
  (let ((rt (open-live-decision-head-runtime model-dir #f dtype-req max-seq)))
    (unless (live-decision-head-runtime? rt)
      (error "start-live-decision-head-http-server!: failed to mount DecisionHead runtime" model-dir))
    (set-default-live-decision-head-runtime! rt)
    (let ((httpd (new-http-server
                   (ServerConfig
                     mux: (make-live-decision-head-http-mux rt)
                     log: (make-quiet-http-log-sink)
                     listen: (list (string-append "inet4:127.0.0.1:" (number->string port-num)))
                     max-connections: 128
                     request-timeout: (IOTimeout 30)
                     response-timeout: (IOTimeout 120)))))
      (Server-start! httpd)
      (values httpd rt))))
