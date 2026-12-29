;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
;;; Feature:   Zero-Mutex Server Epistemic Plane Adapter for RFC-0004
;;;            `ThoughtGraphAST` Epistemic Decode Transducer, Shared Multi-Tenant
;;;            5-Lane FWHT + A/B `PackStore` Capsule Pool, Coupled Epoch/Cone
;;;            Revocation, and 128B `still`-Slab Prometheus Telemetry.
;;;
;;; Strictly ZERO raw OS mutexes (`make-mutex` / `mutex-lock!`), ZERO C/FFI
;;; imports, ZERO `Any` / `ObjectContract.`, and ZERO `runtime -> server`
;;; inversion.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-e2e-decode-harness)

(export
  ;; 1. 128B `still`-Slab Epistemic Serving Telemetry & Prometheus Collector
  default-thought-graph-serving-telemetry-sink
  ThoughtGraphServingCollector.
  reset-thought-graph-serving-telemetry!
  thought-graph-serving-telemetry-snapshot
  thought-graph-serving-telemetry-hash

  ;; 2. OpenAI Request Envelope Detection & Fail-Closed Normalization
  (struct-out thought-graph-request-envelope)
  (struct-out thought-graph-turn-payload)
  thought-graph-request-enabled?
  extract-thought-graph-request-envelope
  parse-thought-graph-turn-payload
  probe-server-thought-graph-l0-warm?

  ;; 3. Lock-Free Shared 5-Lane FWHT Capsule Pool & Epoch/Cone Revocation
  default-thought-graph-fwht-pool
  reset-default-thought-graph-fwht-pool!
  current-thought-graph-serving-epoch
  revoke-thought-graph-serving-epoch!

  ;; 4. Epistemic Turn Execution & OpenAI Metadata Projection
  unified-epistemic-turn-receipt-emitted-text
  unified-epistemic-turn-receipt-warm-l0-short-circuit?
  unified-epistemic-turn-receipt-short-circuited-r1?
  unified-epistemic-turn-receipt-spin-tokens-excised
  unified-epistemic-turn-receipt-peak-slc-kib
  unified-epistemic-turn-receipt-telemetry
  build-thought-graph-openai-metadata
  execute-server-thought-graph-turn!)

;; ============================================================================
;; 1. 128B `still`-Slab Telemetry Sink & `ServingPlaneTelemetryMixin.` Collector
;; ============================================================================

;; Slots:
;;   0=turns-total        1=warm-l0-hits        2=r1-shortcircuits
;;   3=spin-tokens-excised 4=intent-open-blocks 5=epoch-revocations
;;   6=cow-promotions     7=sync-lmhead-zero-chunks
(def default-thought-graph-serving-telemetry-sink
  (make-still-telemetry-sink
    8
    '(thought-graph-serving-turns-total
      thought-graph-serving-warm-l0-hits
      thought-graph-serving-r1-shortcircuits
      thought-graph-serving-spin-tokens-excised
      thought-graph-serving-intent-open-blocks
      thought-graph-serving-epoch-revocations
      thought-graph-serving-cow-promotions
      thought-graph-serving-sync-lmhead-zero-chunks)))

(.def (ThoughtGraphServingCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'thought-graph-transducer-serving-telemetry
  implementation-name: 'still-slab-backed-thought-graph-epistemic-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-thought-graph-serving-telemetry-sink)

(def (reset-thought-graph-serving-telemetry!) => :void
  (telemetry-sink-reset! default-thought-graph-serving-telemetry-sink)
  (void))

(def (%tg-read-slot (idx : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _lst)
                (telemetry-sink-read-slot default-thought-graph-serving-telemetry-sink idx)))
    (:- sum :fixnum)))

(def (%tg-rec! (idx : :fixnum) (delta : :fixnum)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! default-thought-graph-serving-telemetry-sink idx delta))
  (void))

(def (thought-graph-serving-telemetry-snapshot) => :list
  `((turns-total             . ,(%tg-read-slot 0))
    (warm-l0-hits            . ,(%tg-read-slot 1))
    (r1-shortcircuits        . ,(%tg-read-slot 2))
    (spin-tokens-excised     . ,(%tg-read-slot 3))
    (intent-open-blocks      . ,(%tg-read-slot 4))
    (epoch-revocations       . ,(%tg-read-slot 5))
    (cow-promotions          . ,(%tg-read-slot 6))
    (sync-lmhead-zero-chunks . ,(%tg-read-slot 7))
    (serving-epoch           . ,(current-thought-graph-serving-epoch))))

(def (thought-graph-serving-telemetry-hash)
  (let ((s (thought-graph-serving-telemetry-snapshot)))
    (hash ("turns_total"             (cdr (assq 'turns-total s)))
          ("warm_l0_hits"            (cdr (assq 'warm-l0-hits s)))
          ("r1_shortcircuits"        (cdr (assq 'r1-shortcircuits s)))
          ("spin_tokens_excised"     (cdr (assq 'spin-tokens-excised s)))
          ("intent_open_blocks"      (cdr (assq 'intent-open-blocks s)))
          ("epoch_revocations"       (cdr (assq 'epoch-revocations s)))
          ("cow_promotions"          (cdr (assq 'cow-promotions s)))
          ("sync_lmhead_zero_chunks" (cdr (assq 'sync-lmhead-zero-chunks s)))
          ("serving_epoch"           (cdr (assq 'serving-epoch s))))))

;; ============================================================================
;; 2. OpenAI Request Envelope Detection & Fail-Closed Normalization
;; ============================================================================

(defstruct thought-graph-request-envelope
  ((enabled?          : :boolean)
   (grammar-name      : :string)
   (completeness-mode : :symbol)
   (feature-tokens    : :list)
   (lineage-epoch     : :fixnum)
   (spin-tail-budget  : :fixnum)
   (sync-chunk-cap    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-graph-request-envelope)

(def (%req-get obj (key : :string))
  (cond
    ((hash-table? obj)
     (or (hash-get obj key) (hash-get obj (string->symbol key))))
    ((pair? obj)
     (let ((p (or (assoc key obj) (assq (string->symbol key) obj))))
       (and p (cdr p))))
    (else #f)))

(def (thought-graph-request-enabled? req-obj) => :boolean
  (let ((g (%req-get req-obj "thinking_grammar")))
    (or (and (string? g) (string=? g "thought-graph-ast"))
        (eq? g 'thought-graph-ast))))

(def (%normalize-completeness-mode raw) => :symbol
  (cond
    ((eq? raw 'spec-complete) 'spec-complete)
    ((eq? raw 'intent-open)   'intent-open)
    ((and (string? raw) (string=? raw "spec-complete")) 'spec-complete)
    ((and (string? raw) (string=? raw "intent-open"))   'intent-open)
    ;; Fail-closed on unrecognized completeness mode strings -> block silent L0!
    ((or (string? raw) (symbol? raw)) 'intent-open)
    (else 'spec-complete)))

(def (%normalize-feature-tokens raw) => :list
  (if (not (list? raw))
    '()
    (:- (let lp ((xs raw) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((x (car xs)))
              (lp (cdr xs)
                  (cond
                    ((string? x) (cons x acc))
                    ((symbol? x) (cons (symbol->string x) acc))
                    (else acc))))))
        :list)))

(def (extract-thought-graph-request-envelope req-obj
                                             (default-epoch : :fixnum := 0))
  => thought-graph-request-envelope
  (let* ((en?   (thought-graph-request-enabled? req-obj))
         (cmode (%normalize-completeness-mode (%req-get req-obj "completeness_mode")))
         (ftoks (%normalize-feature-tokens (%req-get req-obj "feature_tokens")))
         (ep-r  (%req-get req-obj "lineage_epoch"))
         (cur-e (if (fx> default-epoch 0) default-epoch (current-thought-graph-serving-epoch)))
         (ep    (if (and (fixnum? ep-r) (fx> ep-r 0)) (:- ep-r :fixnum) cur-e))
         (sp-r  (%req-get req-obj "spin_tail_tokens"))
         (sp    (if (and (fixnum? sp-r) (fx>= sp-r 0) (fx<= sp-r 4096)) (:- sp-r :fixnum) 0))
         (sc-r  (%req-get req-obj "sync_chunk_cap"))
         (sc    (if (and (fixnum? sc-r) (fx>= sc-r 1) (fx<= sc-r 64)) (:- sc-r :fixnum) 8)))
    (make-thought-graph-request-envelope
      en? (if en? "thought-graph-ast" "") cmode ftoks ep sp sc)))

(defstruct thought-graph-turn-payload
  ((spec                : ascent-think-spec)
   (goal-id             : :symbol)
   (initial-skeleton    : :string)
   (thought-source      : :string)
   (final-answer-text   : :string)
   (meta-holes          : :list)
   (feature-tokens      : :list)
   (clause-dirty-tokens : :fixnum)
   (min-logit-margin    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-graph-turn-payload)

(def (%sym-atom x)
  (cond ((symbol? x) x)
        ((string? x) (string->symbol x))
        (else #f)))

(def (%parse-sym-pairs raw) => :list
  (if (not (list? raw))
    '()
    (let lp ((xs raw) (acc '())) => :list
      (if (null? xs)
        (reverse acc)
        (let ((it (car xs)))
          (if (and (list? it) (fx= (length it) 2) (%sym-atom (car it)) (%sym-atom (cadr it)))
            (lp (cdr xs) (cons (list (%sym-atom (car it)) (%sym-atom (cadr it))) acc))
            (lp (cdr xs) acc)))))))

(def (%parse-sym-triples raw) => :list
  (if (not (list? raw))
    '()
    (let lp ((xs raw) (acc '())) => :list
      (if (null? xs)
        (reverse acc)
        (let ((it (car xs)))
          (if (and (list? it) (fx= (length it) 3)
                   (%sym-atom (car it)) (%sym-atom (cadr it)) (%sym-atom (caddr it)))
            (lp (cdr xs) (cons (list (%sym-atom (car it)) (%sym-atom (cadr it)) (%sym-atom (caddr it))) acc))
            (lp (cdr xs) acc)))))))

;; Fail-closed parser for `"thought_graph"` request objects carried alongside
;; `"thinking_grammar": "thought-graph-ast"` on `/v1/chat/completions`.
;; Returns `thought-graph-turn-payload` or `#f` when malformed/incomplete.
(def (parse-thought-graph-turn-payload req-obj)
  (let ((tg (%req-get req-obj "thought_graph")))
    (and (thought-graph-request-enabled? req-obj)
         (or (hash-table? tg) (pair? tg))
         (let* ((goal-sym  (%sym-atom (%req-get tg "goal_id")))
                (skel      (%req-get tg "initial_skeleton"))
                (src       (%req-get tg "thought_source"))
                (ans       (%req-get tg "final_answer"))
                (spec-raw  (%req-get tg "spec"))
                (spec-obj  (cond
                             ((ascent-think-spec? spec-raw) spec-raw)
                             ((or (hash-table? spec-raw) (pair? spec-raw))
                              (make-ascent-think-spec
                                (%parse-sym-pairs (%req-get spec-raw "subsumes"))
                                (%parse-sym-pairs (%req-get spec-raw "implies"))
                                (%parse-sym-pairs (%req-get spec-raw "contradicts"))
                                (%parse-sym-triples (%req-get spec-raw "ground_facts"))))
                             (else #f)))
                (mh-raw    (%req-get tg "meta_holes"))
                (mh        (if (list? mh-raw) mh-raw '()))
                (ft-tg     (%normalize-feature-tokens (%req-get tg "feature_tokens")))
                (ft        (if (pair? ft-tg)
                             ft-tg
                             (%normalize-feature-tokens (%req-get req-obj "feature_tokens"))))
                (dirty-r   (%req-get tg "clause_dirty_tokens"))
                (dirty     (if (and (fixnum? dirty-r) (fx>= dirty-r 0)) (:- dirty-r :fixnum) 24))
                (margin-r  (%req-get tg "min_logit_margin"))
                (margin    (if (and (fixnum? margin-r) (fx>= margin-r 0)) (:- margin-r :fixnum) 52)))
           (and goal-sym
                (ascent-think-spec? spec-obj)
                (string? skel)
                (string? src)
                (string? ans)
                (make-thought-graph-turn-payload
                  (:- spec-obj ascent-think-spec)
                  (:- goal-sym :symbol)
                  (:- skel :string)
                  (:- src :string)
                  (:- ans :string)
                  mh ft dirty margin))))))

;; Lock-free zero-GPU L0 probe: returns `#t` iff a certified clear-margin
;; capsule (locally distilled or admitted via Super-Byzantine Gossip) is active
;; in the shared FWHT pool for `(spec, goal-id, feature-tokens, lineage-epoch)`
;; AND the request is NOT `'intent-open` (Autonomy Firewall R2).
(def (probe-server-thought-graph-l0-warm? req-obj
                                          (payload : thought-graph-turn-payload)
                                          pool-opt: (pool-opt #f))
  => :boolean
  (using (pl payload :- thought-graph-turn-payload)
    (let* ((env (extract-thought-graph-request-envelope req-obj))
           (cm  (thought-graph-request-envelope-completeness-mode env)))
      (if (not (eq? cm 'spec-complete))
        #f
        (let* ((pool (if (thought-fwht-shared-capsule-pool? pool-opt)
                       (:- pool-opt thought-fwht-shared-capsule-pool)
                       (default-thought-graph-fwht-pool)))
               (ft   (if (pair? pl.feature-tokens)
                       pl.feature-tokens
                       (thought-graph-request-envelope-feature-tokens env)))
               (pv   (fwht-capsule-pool-probe!
                       pool pl.spec pl.goal-id
                       feature-tokens: ft
                       lineage-epoch: (thought-graph-request-envelope-lineage-epoch env))))
          (eq? (thought-fwht-pool-probe-verdict-status pv) 'hit-zero-rereason))))))

;; ============================================================================
;; 3. Lock-Free Shared 5-Lane FWHT Capsule Pool & Epoch/Cone Revocation
;; ============================================================================

(def %serving-tg-epoch-b (make-atomic-fxbox 1))
(def %serving-tg-pool-ab (make-atomic-box #f))

(def (current-thought-graph-serving-epoch) => :fixnum
  (:- (atomic-fxbox-ref %serving-tg-epoch-b (memory-order acquire)) :fixnum))

(def (default-thought-graph-fwht-pool) => thought-fwht-shared-capsule-pool
  (let ((cur (atomic-box-ref %serving-tg-pool-ab (memory-order acquire))))
    (if (thought-fwht-shared-capsule-pool? cur)
      (:- cur thought-fwht-shared-capsule-pool)
      (let* ((ep    (current-thought-graph-serving-epoch))
             (fresh (create-thought-fwht-shared-capsule-pool 64 ep 1))
             (prev  (atomic-box-compare-and-swap!
                      %serving-tg-pool-ab cur fresh (memory-order acquire-release))))
        (if (eq? prev cur)
          fresh
          (if (thought-fwht-shared-capsule-pool? prev)
            (:- prev thought-fwht-shared-capsule-pool)
            (default-thought-graph-fwht-pool)))))))

(def (reset-default-thought-graph-fwht-pool! (initial-epoch : :fixnum := 1)) => :void
  (atomic-fxbox-set! %serving-tg-epoch-b (fxmax 1 initial-epoch) (memory-order release))
  (atomic-box-set! %serving-tg-pool-ab #f (memory-order release))
  (void))

;; Coupled monotonic epoch bump + surgical causal-cone invalidation on the
;; shared 5-Lane FWHT `EpistemicTlbSlab.` pool (and optional Byzantine mesh node).
;; Returns `(values new-epoch revoked-slots)`.
(def (revoke-thought-graph-serving-epoch! (dirty-cone-mask : :fixnum := #b1111)
                                          pool-opt:      (pool-opt      #f)
                                          mesh-node-opt: (mesh-node-opt #f))
  (let* ((new-ep (fx+ (atomic-fxbox-fetch-add! %serving-tg-epoch-b 1 (memory-order acquire-release)) 1))
         (revoked
           (cond
             ((byzantine-capsule-mesh-node? mesh-node-opt)
              (let ((res (revoke-capsule-mesh-epoch-and-cone!
                           (:- mesh-node-opt byzantine-capsule-mesh-node)
                           dirty-cone-mask
                           purge-bitset?: #t)))
                (:- (cdr res) :fixnum)))
             (else
              (let ((p (if (thought-fwht-shared-capsule-pool? pool-opt)
                         (:- pool-opt thought-fwht-shared-capsule-pool)
                         (default-thought-graph-fwht-pool))))
                (fwht-capsule-pool-invalidate-cone! p dirty-cone-mask))))))
    (%tg-rec! 5 1)
    (values new-ep revoked)))

;; ============================================================================
;; 4. Epistemic Turn Execution & OpenAI Metadata Projection
;; ============================================================================

(def (build-thought-graph-openai-metadata (rcpt : unified-epistemic-turn-receipt)
                                          (env  : thought-graph-request-envelope))
  (using ((r rcpt :- unified-epistemic-turn-receipt)
          (e env  :- thought-graph-request-envelope))
    (let* ((tel (:- r.telemetry epistemic-decode-telemetry))
           (nsr-pct (inexact->exact (round (fl* (epistemic-decode-telemetry-nsr tel) 100.0)))))
      (hash ("thinking_grammar"        "thought-graph-ast")
            ("completeness_mode"       (symbol->string e.completeness-mode))
            ("lineage_epoch"           e.lineage-epoch)
            ("warm_l0_short_circuit"   r.warm-l0-short-circuit?)
            ("short_circuited_r1"      r.short-circuited-r1?)
            ("spin_tokens_excised"     r.spin-tokens-excised)
            ("l0_tlb_tokens"           (epistemic-decode-telemetry-l0-tlb-tokens tel))
            ("tier0_forced_tokens"     (epistemic-decode-telemetry-tier0-forced-tokens tel))
            ("l3_neural_waves"         (epistemic-decode-telemetry-l3-neural-waves tel))
            ("lazy_kv_sync_waves"      (epistemic-decode-telemetry-lazy-kv-sync-waves tel))
            ("intent_open_blocks"      (epistemic-decode-telemetry-intent-open-blocks tel))
            ("dram_bytes_read"         (epistemic-decode-telemetry-dram-bytes-read tel))
            ("neural_silence_ratio_pct" nsr-pct)
            ("zero_ulp_verified"       (epistemic-decode-telemetry-zero-ulp-verified? tel))
            ("peak_slc_kib"            r.peak-slc-kib)
            ("cow_promotions"          r.cow-promotions)
            ("cow_reclamations"        r.cow-reclamations)
            ("sync_lmhead_zero_chunks" r.sync-lmhead-zero-chunks)
            ("packstore_gen"           r.packstore-gen)
            ("min_vsync_headroom_us"   r.min-vsync-headroom-us)))))

;; Execute one RFC-0004 `ThoughtGraphAST` epistemic decode turn on the zero-mutex
;; server plane, recording lock-free `still` telemetry and crediting
;; `ResidencyWaveGuard` on zero-GPU Tier-L0 warm capsule hits.
;; Returns `(values receipt metadata-hash envelope)`.
(def (execute-server-thought-graph-turn!
       req-obj
       (spec                : ascent-think-spec)
       (goal-id             : :symbol)
       (initial-skeleton    : :string)
       (thought-source      : :string)
       (final-answer-text   : :string)
       meta-holes:          (meta-holes          : :list   := '())
       feature-tokens:      (feature-tokens      : :list   := '())
       clause-dirty-tokens: (clause-dirty-tokens : :fixnum := 24)
       risk-profile-opt:    (risk-profile-opt    #f)
       fwht-pool-opt:       (fwht-pool-opt       #f)
       packstore-dir-opt:   (packstore-dir-opt   #f)
       mesh-node-opt:       (mesh-node-opt       #f)
       frame-bank-opt:      (frame-bank-opt      #f)
       emmu-opt:            (emmu-opt            #f)
       min-logit-margin:    (min-logit-margin    : :fixnum := 52))
  (let* ((env      (extract-thought-graph-request-envelope req-obj))
         (eff-ft   (if (pair? feature-tokens)
                     feature-tokens
                     (thought-graph-request-envelope-feature-tokens env)))
         (eff-pool (cond
                     ((thought-fwht-shared-capsule-pool? fwht-pool-opt) fwht-pool-opt)
                     ((byzantine-capsule-mesh-node? mesh-node-opt) #f)
                     (else (default-thought-graph-fwht-pool))))
         (rcpt     (run-unified-epistemic-decode-turn!
                     spec goal-id initial-skeleton thought-source final-answer-text
                     meta-holes: meta-holes
                     feature-tokens: eff-ft
                     completeness-mode: (thought-graph-request-envelope-completeness-mode env)
                     spin-tail-tokens: (thought-graph-request-envelope-spin-tail-budget env)
                     clause-dirty-tokens: clause-dirty-tokens
                     risk-profile-opt: risk-profile-opt
                     fwht-pool-opt: eff-pool
                     packstore-dir-opt: packstore-dir-opt
                     mesh-node-opt: mesh-node-opt
                     frame-bank-opt: frame-bank-opt
                     emmu-opt: emmu-opt
                     lineage-epoch: (thought-graph-request-envelope-lineage-epoch env)
                     min-logit-margin: min-logit-margin
                     sync-chunk-cap: (thought-graph-request-envelope-sync-chunk-cap env)))
         (tel      (unified-epistemic-turn-receipt-telemetry rcpt))
         (cap-opt  (unified-epistemic-turn-receipt-exported-capsule-opt rcpt))
         (_pub     (when (and (thought-fwht-shared-capsule-pool? eff-pool)
                              (not (byzantine-capsule-mesh-node? mesh-node-opt))
                              (not (unified-epistemic-turn-receipt-warm-l0-short-circuit? rcpt))
                              (eq? (thought-graph-request-envelope-completeness-mode env) 'spec-complete)
                              (thought-certified-lemma-capsule? cap-opt))
                     (fwht-capsule-pool-publish!
                       (:- eff-pool thought-fwht-shared-capsule-pool)
                       (:- cap-opt thought-certified-lemma-capsule)
                       spec
                       feature-tokens: eff-ft
                       footprint-mask: #b0010
                       spec-complete?: #t)))
         (meta-h   (build-thought-graph-openai-metadata rcpt env)))
    (%tg-rec! 0 1)
    (when (unified-epistemic-turn-receipt-warm-l0-short-circuit? rcpt)
      (%tg-rec! 1 1)
      (residency-wave-guard-record-zero-gpu-save!))
    (when (unified-epistemic-turn-receipt-short-circuited-r1? rcpt)
      (%tg-rec! 2 1))
    (%tg-rec! 3 (unified-epistemic-turn-receipt-spin-tokens-excised rcpt))
    (%tg-rec! 4 (epistemic-decode-telemetry-intent-open-blocks tel))
    (%tg-rec! 6 (unified-epistemic-turn-receipt-cow-promotions rcpt))
    (%tg-rec! 7 (unified-epistemic-turn-receipt-sync-lmhead-zero-chunks rcpt))
    (values rcpt meta-h env)))
