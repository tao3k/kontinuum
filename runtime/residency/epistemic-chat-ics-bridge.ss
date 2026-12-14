;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge
;;;
;;; Closed-Loop Live Silicon Bridge connecting `EpistemicChatSession.`
;;; (`epistemic-chat-session.ss`), the standalone SSOT `Runtime.InferenceContext`
;;; package (`runtime/inference-context/`), and the consolidated Silicon Pyramidal
;;; Bridge feature (`runtime/inference-context/features/silicon-pyramidal-bridge/`):
;;;   1. Model-blind hardware & GPU topology auto-discovery (`SWA` vs `Global` vs
;;;      `GDN`, `head-dim`, `rotary-dim`, `rope-theta`, `kv-dtype`).
;;;   2. Lossless multi-turn `OrgContext` x `C4` causal ingestion (`Root -> Q_t -> A_t`,
;;;      `SCC = 0`, exact byte conservation, `extra-llm-calls = 0`).
;;;   3. Live Metal 3 Hybrid Frequency-Split 3-Level Pyramidal audit over global
;;;      attention FP16/FP32 KV tensors (`total-false-skips == 0`, monotonic
;;;      Hybrid <= Box tightening, SWA/GDN layers excluded by topology).
;;;   4. Wait-free CAS-COW `Context <-> Decode` Resonance Bus with strict deadband
;;;      hysteresis, Dual-Channel Graph Jump (`ISO GQL` U `Pyramidal` + `RESONATED_WITH`
;;;      writeback), F12 `Proposer != Endorser` hot-turn trigger endorsement,
;;;      F14 lossless Tier-3 PackStore demote/wake (`0` regret), and F15 selective
;;;      CoW MVCC `Cone+` retraction (`O(blast_radius)`, `0` ghosts) — strictly
;;;      isolated from the primary `0-ULP` decode token stream
;;;      (`EpistemicSessionIcsBridgeSafety.lean` + `SelectiveConeRetractionAndPackStoreRecall.lean`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals, ZERO hardcoded model tables or host paths.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/residency/epistemic-chat-super-topm
        :tao3k/kontinuum/runtime/inference-context/types
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/objects
        :tao3k/kontinuum/runtime/inference-context/lifecycle
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/subspace-bounds
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/pyramidal-index
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/thermodynamic-router
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/cross-layer-allocator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/materializer
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/residency-resonance
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge)

(export
  (struct-out epistemic-chat-ics-silicon-audit)
  (struct-out epistemic-chat-ics-thermo-audit)
  (struct-out ics-waterfill-sweep-entry)
  (struct-out epistemic-chat-ics-turn-report)
  (struct-out epistemic-chat-ics-bridge)
  open-epistemic-chat-ics-bridge
  epistemic-chat-ics-topology
  epistemic-chat-ics-snapshot
  epistemic-chat-ics-packstore
  epistemic-chat-ics-ingest-turn!
  epistemic-chat-ics-demote-cold!
  epistemic-chat-ics-recall-cold!
  epistemic-chat-ics-retract-causal-cone!
  epistemic-chat-ics-live-pyramidal-audit!
  epistemic-chat-ics-live-thermodynamic-audit!
  epistemic-chat-ics-live-thermodynamic-sweep!
  epistemic-chat-ics-live-waterfilling-sweep!
  epistemic-chat-ics-dual-jump!
  epistemic-chat-ics-endorse-trigger!
  epistemic-chat-ics-run-turn!
  epistemic-chat-ics-attach-super-topm!
  epistemic-chat-ics-detach-super-topm!
  epistemic-chat-ics-super-topm-stats
  epistemic-chat-ics-stats
  EpistemicChatIcsBridge.)

(defstruct epistemic-chat-ics-silicon-audit
  ((live-positions    : :fixnum)
   (audited-layers    : :fixnum)
   (total-blocks      : :fixnum)
   (box-surviving     : :fixnum)
   (hybrid-surviving  : :fixnum)
   (total-false-skips : :fixnum)
   (hybrid-dom-layers : :fixnum)
   (mean-box-slack    : :flonum)
   (mean-hybrid-slack : :flonum))
  transparent: #t
  final: #t)

(defstruct epistemic-chat-ics-thermo-audit
  ((live-positions          : :fixnum)
   (audited-layers          : :fixnum)
   (total-blocks            : :fixnum)
   (selected-blocks         : :fixnum)
   (routing-track           : :symbol)
   (score-mode              : :symbol)
   (ucb-beta                : :flonum)
   (top-m                   : :fixnum)
   (argmax-preserved-layers : :fixnum)
   (mean-retained-mass      : :flonum)
   (min-retained-mass       : :flonum)
   (mean-l1-error-bound     : :flonum)
   (mean-concentration-gain : :flonum)
   (mean-kv-reduction       : :flonum)
   (admissible-layers       : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-chat-ics-turn-report
  ((turn-seq          : :fixnum)
   (prompt-id         : :string)
   (reply-id          : :string)
   (reply-text        : :string)
   (reply-ids         : :list)
   (decode-ms         : :flonum)
   (nan-count         : :fixnum)
   (scc-zero?         : :boolean)
   (durable-bytes     : :fixnum)
   (extra-llm-calls   : :fixnum)
   (resonance-action  : :symbol)
   (resonance-tier    : :symbol)
   (silicon-audit     : :t)
   (jump-plan         : :t))
  transparent: #t
  final: #t)

;; Unified immutable bridge state committed via ONE linearizable CAS-COW `state-box`
;; (`UnifiedAtomicIcsStoresSafety.lean` Theorems 5..6 & `[RED-NEG-BRIDGE-POISON]`).
(defstruct epistemic-chat-ics-state
  ((snap            : org-context-snapshot)
   (packstore       : org-packstore)
   (tail-id         : :string)
   (turn-seq        : :fixnum)
   (retracted-atoms : :fixnum)
   (last-audit      : :t))
  final: #t)

(defstruct epistemic-chat-ics-bridge
  ((chat-drv-opt    : :t)       ;; `#f` (headless/PBT) or live `epistemic-chat-driver`
   (topology-opt    : :t)       ;; `#f` or auto-discovered `ics-gpu-topology`
   (budget          : hardware-context-budget)
   (state-box       : :t)       ;; single wait-free CAS-COW atomic-box of `epistemic-chat-ics-state`
   (bus             : ics-resonance-bus)
   (extra-llm-calls : :fixnum)) ;; strictly `0` (Zero-LLM Maxwell invariant)
  final: #t)

(def (%cas-update! (box :~ atomic-box?) (fn : :procedure))
  (let loop ()
    (let* ((old (atomic-box-ref box (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
        nxt
        (loop)))))

(def (%make-root-snapshot (cut-id : :string) (root-text : :string)) => org-context-snapshot
  (let* ((empty (make-empty-org-context-snapshot cut-id))
         (chash (c4-fnv1a-64-string (string-append "root|" root-text)))
         (root  (org-context-atom
                  "root" 0 0 '() 0 (string-length root-text) root-text chash
                  #t #t 'org-root "slab:root:e1" 1 1
                  '() '() '() 0.0 0.0)))
    (let-values (((_ok? _why s1) (org-context-add-atom empty root)))
      s1)))

;; Open a closed-loop `EpistemicChatIcsBridge` wrapping either a live
;; `epistemic-chat-driver` (auto-discovering GPU topology with zero model tables)
;; or `#f` for pure algebraic/headless testing.
(def (open-epistemic-chat-ics-bridge
       chat-drv-opt
       cut-id:         (cut-id "ics-live-cut")
       root-text:      (root-text "* Session Root\n")
       budget:         (budget (.@ LowSpecWorkstationBudget. budget))
       fold-thresh:    (fold-thresh 25)
       promote-thresh: (promote-thresh 75)) => epistemic-chat-ics-bridge
  (let* ((topo (and (epistemic-chat-driver? chat-drv-opt)
                    (let ((prog (model-session-graph
                                  (epistemic-chat-driver-sess
                                    (:- chat-drv-opt epistemic-chat-driver)))))
                      (ics-discover-gpu-topology prog))))
         (snap0 (%make-root-snapshot cut-id root-text))
         (anchor-dig (number->string (c4-fnv1a-64-string (string-append cut-id "|" root-text))))
         (bus (create-ics-resonance-bus
                anchor-dig
                fold-thresh: fold-thresh
                promote-thresh: promote-thresh)))
    (make-epistemic-chat-ics-bridge
      chat-drv-opt
      topo
      budget
      (make-atomic-box
        (make-epistemic-chat-ics-state snap0 (make-empty-org-packstore) "root" 0 0 #f))
      bus
      0)))

(def (epistemic-chat-ics-topology (bridge : epistemic-chat-ics-bridge))
  (epistemic-chat-ics-bridge-topology-opt bridge))

(def (epistemic-chat-ics-snapshot (bridge : epistemic-chat-ics-bridge)) => org-context-snapshot
  (epistemic-chat-ics-state-snap
    (atomic-box-ref (epistemic-chat-ics-bridge-state-box bridge) (memory-order acquire))))

(def (epistemic-chat-ics-packstore (bridge : epistemic-chat-ics-bridge)) => org-packstore
  (epistemic-chat-ics-state-packstore
    (atomic-box-ref (epistemic-chat-ics-bridge-state-box bridge) (memory-order acquire))))

;; Lossless single-atom causal turn ingestion (`parent -> Q_t -> A_t`) preserving `SCC = 0`,
;; exact byte conservation, linear causal tail anchor, and fail-closed non-poisoning on error
;; (`UnifiedAtomicIcsStoresSafety.lean` Theorem 5 & `[RED-NEG-BRIDGE-POISON]`).
;; Optional `parent-id:` allows creating orthogonal sibling causal branches (e.g. `"root"`).
(def (epistemic-chat-ics-ingest-turn!
       (bridge : epistemic-chat-ics-bridge)
       (prompt-text : :string)
       (reply-text : :string)
       parent-id: (parent-id-opt #f))
  (using (b bridge :- epistemic-chat-ics-bridge)
    (let loop ()
      (let* ((old       (atomic-box-ref b.state-box (memory-order acquire)))
             (cur-snap  (epistemic-chat-ics-state-snap old))
             (parent-id (if (string? parent-id-opt)
                          parent-id-opt
                          (epistemic-chat-ics-state-tail-id old)))
             (tseq      (fx+ (epistemic-chat-ics-state-turn-seq old) 1))
             (qid       (string-append "turn-q-" (number->string tseq)))
             (aid       (string-append "turn-a-" (number->string tseq))))
        (let-values (((ok1 why1 s1)
                      (org-context-extend-causal-branch
                        cur-snap parent-id qid 1 prompt-text 'FOLLOWS)))
          (unless ok1
            (error "epistemic-chat-ics-ingest-turn!: prompt causal extension failed (tail anchor preserved)"
                   why1 parent-id qid))
          (let-values (((ok2 why2 s2)
                        (org-context-extend-causal-branch
                          s1 qid aid 1 reply-text 'DERIVED_FROM)))
            (unless ok2
              (error "epistemic-chat-ics-ingest-turn!: reply causal extension failed (tail anchor preserved)"
                     why2 qid aid))
            (let ((nxt (make-epistemic-chat-ics-state
                         s2
                         (epistemic-chat-ics-state-packstore old)
                         aid
                         tseq
                         (epistemic-chat-ics-state-retracted-atoms old)
                         (epistemic-chat-ics-state-last-audit old))))
              (if (eq? (atomic-box-compare-and-swap! b.state-box old nxt
                                                     (memory-order acquire-release))
                       old)
                (values tseq qid aid)
                (loop)))))))))

;; F14: Non-destructive atomic demotion of a quiet-past atom from hot Tier-1 residency
;; into lossless Tier-3 PackStore (`hot_bytes' + pack_bytes' == hot_bytes + pack_bytes`).
;; Updates `ics-resonance-bus` to folded cold tier without touching primary decode stream.
(def (epistemic-chat-ics-demote-cold!
       (bridge : epistemic-chat-ics-bridge)
       (atom-id : :string))
  (using (b bridge :- epistemic-chat-ics-bridge)
    (let loop ()
      (let ((old (atomic-box-ref b.state-box (memory-order acquire))))
        (let-values (((ok? why ns np)
                      (org-context-demote-atom-to-packstore
                        (epistemic-chat-ics-state-snap old)
                        (epistemic-chat-ics-state-packstore old)
                        atom-id)))
          (let ((nxt (make-epistemic-chat-ics-state
                       ns
                       np
                       (epistemic-chat-ics-state-tail-id old)
                       (epistemic-chat-ics-state-turn-seq old)
                       (epistemic-chat-ics-state-retracted-atoms old)
                       (epistemic-chat-ics-state-last-audit old))))
            (if (eq? (atomic-box-compare-and-swap! b.state-box old nxt
                                                   (memory-order acquire-release))
                     old)
              (begin
                (when ok?
                  (ics-resonance-bus-step! b.bus atom-id 0 100 1000))
                (values ok? why))
              (loop))))))))

;; F14: Exact 0-regret lossless cold recall from Tier-3 PackStore back into hot residency
;; on a non-stationary query shift (`[REFUTE-LIT-2]` / Theorem ICS-17b).
(def (epistemic-chat-ics-recall-cold!
       (bridge : epistemic-chat-ics-bridge)
       (atom-id : :string))
  (using (b bridge :- epistemic-chat-ics-bridge)
    (let loop ()
      (let ((old (atomic-box-ref b.state-box (memory-order acquire))))
        (let-values (((ok? why woken ns np)
                      (org-context-wake-atom-from-packstore
                        (epistemic-chat-ics-state-snap old)
                        (epistemic-chat-ics-state-packstore old)
                        atom-id)))
          (let ((nxt (make-epistemic-chat-ics-state
                       ns
                       np
                       (epistemic-chat-ics-state-tail-id old)
                       (epistemic-chat-ics-state-turn-seq old)
                       (epistemic-chat-ics-state-retracted-atoms old)
                       (epistemic-chat-ics-state-last-audit old))))
            (if (eq? (atomic-box-compare-and-swap! b.state-box old nxt
                                                   (memory-order acquire-release))
                     old)
              (begin
                (when ok?
                  (ics-resonance-bus-step! b.bus atom-id 100 100 1000))
                (values ok? why woken))
              (loop))))))))

;; F15: Selective Copy-on-Write MVCC `Cone+(target-id)` causal retraction (`O(blast_radius)`):
;; removes strictly `Cone+(target-id)` atoms/edges (`0` ghosts), retires strictly `|Cone+|`
;; slabs for QSBR, keeps orthogonal branches 100% lossless, and refuses `Stratum-0`!
(def (epistemic-chat-ics-retract-causal-cone!
       (bridge : epistemic-chat-ics-bridge)
       (target-id : :string))
  (using (b bridge :- epistemic-chat-ics-bridge)
    (let loop ()
      (let ((old (atomic-box-ref b.state-box (memory-order acquire))))
        (let-values (((ok? why blast ids ns)
                      (org-context-retract-causal-cone
                        (epistemic-chat-ics-state-snap old)
                        target-id)))
          (let* ((next-retracted (if (and ok? (fx> blast 0))
                                   (fx+ (epistemic-chat-ics-state-retracted-atoms old) blast)
                                   (epistemic-chat-ics-state-retracted-atoms old)))
                 (nxt (make-epistemic-chat-ics-state
                        ns
                        (epistemic-chat-ics-state-packstore old)
                        (epistemic-chat-ics-state-tail-id old)
                        (epistemic-chat-ics-state-turn-seq old)
                        next-retracted
                        (epistemic-chat-ics-state-last-audit old))))
            (if (eq? (atomic-box-compare-and-swap! b.state-box old nxt
                                                   (memory-order acquire-release))
                     old)
              (values ok? why blast ids)
              (loop))))))))

;; Model-blind live Metal 3 Hybrid Frequency-Split 3-Level Pyramidal audit over
;; ALL auto-discovered global attention layers (`swa-win == 0`, excluding SWA & GDN,
;; `EpistemicSessionIcsBridgeSafety.lean` Theorem 4 & `[RED-NEG 83]`).
(def (epistemic-chat-ics-live-pyramidal-audit!
       (bridge : epistemic-chat-ics-bridge)
       (live-positions : :fixnum)
       margin: (margin 18.0)) => epistemic-chat-ics-silicon-audit
  (using (b bridge :- epistemic-chat-ics-bridge)
    (if (or (not (epistemic-chat-driver? b.chat-drv-opt))
            (not (ics-gpu-topology? b.topology-opt))
            (fx<= live-positions 0))
      (make-epistemic-chat-ics-silicon-audit 0 0 0 0 0 0 0 0.0 0.0)
      (let* ((prog (model-session-graph
                     (epistemic-chat-driver-sess (:- b.chat-drv-opt epistemic-chat-driver))))
             (topo (:- b.topology-opt ics-gpu-topology))
             (layers (ics-gpu-topology-attn-layers topo))
             (n-layers (vector-length layers))
             (audited 0)
             (tot-blks 0)
             (box-surv 0)
             (hyb-surv 0)
             (tot-fs 0)
             (dom-cnt 0)
             (sum-box-slack 0.0)
             (sum-hyb-slack 0.0))
        (do ((li 0 (fx+ li 1))) ((fx>= li n-layers))
          (let ((ly (vector-ref layers li)))
            (when (fx= (ics-gpu-attn-layer-info-swa-win ly) 0)
              (let-values (((idx keys-f32)
                            (ics-build-live-layer-pyramid prog ly live-positions)))
                (let* ((q-f32 (ics-extract-live-layer-query-f32 prog ly))
                       (scale (ics-u32-bits->f32 (ics-gpu-attn-layer-info-scale-u32 ly)))
                       (d     (ics-gpu-attn-layer-info-head-dim ly))
                       (l0    (ics-pyramid-index-level-zero idx))
                       (stride (ics-pyramid-index-leaf-stride idx))
                       (nblks (vector-length l0))
                       (bmax  (make-f32vector nblks -1e30))
                       (rmax  (let lp ((t 0) (m -1e30))
                                (if (fx>= t live-positions)
                                  m
                                  (let ((off (fx* t d))
                                        (dot 0.0))
                                    (do ((j 0 (fx+ j 1))) ((fx>= j d))
                                      (set! dot (fl+ dot (fl* (f32vector-ref q-f32 j)
                                                              (f32vector-ref keys-f32 (fx+ off j))))))
                                    (let ((sc (fl* scale dot))
                                          (bi (fxquotient t stride)))
                                      (when (fl> sc (f32vector-ref bmax bi))
                                        (f32vector-set! bmax bi sc))
                                      (lp (fx+ t 1) (flmax m sc)))))))
                       (qres  (ics-pyramidal-query-surviving idx q-f32 scale rmax margin: margin))
                       (fs    (ics-pyramidal-verify-zero-false-skip
                                idx keys-f32 q-f32 scale rmax qres margin: margin))
                       (hsurv (length (ics-pyramid-query-result-surviving-leaves qres)))
                       (cut   (fl- rmax margin))
                       (fp    (ics-pyramid-index-fast-pair-indices idx))
                       (sd    (ics-pyramid-index-slow-dim-indices idx))
                       (soffs (ics-pyramid-index-subspace-offsets idx))
                       (qfast (let* ((nf (u32vector-length fp))
                                     (v  (make-f32vector nf 0.0)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i nf) v)
                                  (let* ((p  (u32vector-ref fp i))
                                         (qx (f32vector-ref q-f32 (fx* p 2)))
                                         (qy (f32vector-ref q-f32 (fx+ (fx* p 2) 1))))
                                    (f32vector-set! v i (flsqrt (fl+ (fl* qx qx) (fl* qy qy))))))))
                       (qslow (let ((ns (u32vector-length sd)) (sq 0.0))
                                (do ((i 0 (fx+ i 1))) ((fx>= i ns) (flsqrt sq))
                                  (let ((qv (f32vector-ref q-f32 (u32vector-ref sd i))))
                                    (set! sq (fl+ sq (fl* qv qv)))))))
                       (qsub  (ics-precompute-query-subspace-norms q-f32 sd soffs))
                       (bsurv 0)
                       (layer-box-sl 0.0)
                       (layer-hyb-sl 0.0))
                  (do ((bi 0 (fx+ bi 1))) ((fx>= bi nblks))
                    (let* ((ts  (fx* bi stride))
                           (te  (fxmin live-positions (fx+ ts stride)))
                           (em  (f32vector-ref bmax bi))
                           (bub (fl* scale (ics-node-axis-box-upper-bound keys-f32 d ts te q-f32)))
                           (hub (fl* scale (ics-node-hybrid-upper-bound idx (vector-ref l0 bi) q-f32 qfast qslow qsub))))
                      (when (fl> bub cut) (set! bsurv (fx+ bsurv 1)))
                      (set! layer-box-sl (fl+ layer-box-sl (fl- bub em)))
                      (set! layer-hyb-sl (fl+ layer-hyb-sl (fl- hub em)))))
                  (set! audited (fx+ audited 1))
                  (set! tot-blks (fx+ tot-blks nblks))
                  (set! box-surv (fx+ box-surv bsurv))
                  (set! hyb-surv (fx+ hyb-surv hsurv))
                  (set! tot-fs (fx+ tot-fs fs))
                  (set! sum-box-slack (fl+ sum-box-slack layer-box-sl))
                  (set! sum-hyb-slack (fl+ sum-hyb-slack layer-hyb-sl))
                  (when (and (fx<= hsurv bsurv) (fl<= layer-hyb-sl (fl+ layer-box-sl 1e-4)))
                    (set! dom-cnt (fx+ dom-cnt 1))))))))
        (let* ((inv-b (if (fx> tot-blks 0) (fl/ 1.0 (exact->inexact tot-blks)) 0.0))
               (rep (make-epistemic-chat-ics-silicon-audit
                      live-positions audited tot-blks box-surv hyb-surv tot-fs dom-cnt
                      (fl* sum-box-slack inv-b)
                      (fl* sum-hyb-slack inv-b))))
          (%cas-update!
            b.state-box
            (lambda (old)
              (make-epistemic-chat-ics-state
                (epistemic-chat-ics-state-snap old)
                (epistemic-chat-ics-state-packstore old)
                (epistemic-chat-ics-state-tail-id old)
                (epistemic-chat-ics-state-turn-seq old)
                (epistemic-chat-ics-state-retracted-atoms old)
                rep)))
          rep)))))

;; Evaluate one `(routing-track top-m score-mode ucb-beta)` configuration across
;; pre-built global layer snapshots `((idx keys-f32 q-f32 scale) ...)`.
(def (%eval-thermo-audit-over-snapshots
       (live-positions : :fixnum)
       (snapshots : :list)
       (routing-track : :symbol)
       (top-m : :fixnum)
       (score-mode : :symbol)
       (ucb-beta : :flonum)
       (pin-sink? : :boolean)
       (pin-recent? : :boolean)) => epistemic-chat-ics-thermo-audit
  (let ((audited 0)
        (tot-blks 0)
        (sel-blks 0)
        (amax-ok 0)
        (admit-ok 0)
        (sum-ret 0.0)
        (min-ret 1.0)
        (sum-l1 0.0)
        (sum-gain 0.0)
        (sum-red 0.0))
    (for-each
      (lambda (snap)
        (let* ((idx      (vector-ref snap 0))
               (keys-f32 (vector-ref snap 1))
               (q-f32    (vector-ref snap 2))
               (scale    (vector-ref snap 3))
               (n0       (vector-length (ics-pyramid-index-level-zero idx)))
               (eff-m    (fxmax 1 (fxmin top-m n0)))
               (rt       (ics-pyramidal-stage-one-route
                           idx q-f32 scale eff-m
                           routing-track: routing-track
                           score-mode: score-mode
                           ucb-beta: ucb-beta
                           pin-sink?: pin-sink?
                           pin-recent?: pin-recent?))
               (cert     (ics-pyramidal-certify-thermodynamic-route
                           idx keys-f32 q-f32 scale rt))
               (ret      (ics-silicon-thermo-cert-retained-mass cert)))
          (set! audited (fx+ audited 1))
          (set! tot-blks (fx+ tot-blks n0))
          (set! sel-blks (fx+ sel-blks (length (ics-silicon-thermo-route-selected-leaves rt))))
          (when (ics-silicon-thermo-cert-argmax-preserved? cert)
            (set! amax-ok (fx+ amax-ok 1)))
          (when (ics-silicon-thermo-cert-strict-track-admissible? cert)
            (set! admit-ok (fx+ admit-ok 1)))
          (set! sum-ret (fl+ sum-ret ret))
          (when (fl< ret min-ret) (set! min-ret ret))
          (set! sum-l1 (fl+ sum-l1 (ics-silicon-thermo-cert-l1-error-bound cert)))
          (set! sum-gain (fl+ sum-gain (ics-silicon-thermo-cert-concentration-gain cert)))
          (set! sum-red (fl+ sum-red (ics-silicon-thermo-route-kv-block-reduction rt)))))
      snapshots)
    (let ((inv-l (if (fx> audited 0) (fl/ 1.0 (exact->inexact audited)) 0.0)))
      (make-epistemic-chat-ics-thermo-audit
        live-positions audited tot-blks sel-blks routing-track score-mode ucb-beta top-m
        amax-ok
        (fl* sum-ret inv-l)
        (if (fx> audited 0) min-ret 0.0)
        (fl* sum-l1 inv-l)
        (if (fx> audited 0) (fl* sum-gain inv-l) 1.0)
        (if (fx> audited 0) (fl* sum-red inv-l) 1.0)
        admit-ok))))

(def (%capture-global-layer-snapshots
       (bridge : epistemic-chat-ics-bridge)
       (live-positions : :fixnum)) => :list
  (using (b bridge :- epistemic-chat-ics-bridge)
    (if (or (not (epistemic-chat-driver? b.chat-drv-opt))
            (not (ics-gpu-topology? b.topology-opt))
            (fx<= live-positions 0))
      '()
      (let* ((prog     (model-session-graph
                         (epistemic-chat-driver-sess (:- b.chat-drv-opt epistemic-chat-driver))))
             (topo     (:- b.topology-opt ics-gpu-topology))
             (layers   (ics-gpu-topology-attn-layers topo))
             (n-layers (vector-length layers))
             (acc      '()))
        (do ((li 0 (fx+ li 1))) ((fx>= li n-layers) (reverse acc))
          (let ((ly (vector-ref layers li)))
            (when (fx= (ics-gpu-attn-layer-info-swa-win ly) 0)
              (let-values (((idx keys-f32)
                            (ics-build-live-layer-pyramid prog ly live-positions)))
                (let* ((q-grp (ics-extract-live-layer-gqa-queries-f32 prog ly))
                       (q-f32 (car q-grp))
                       (scale (ics-u32-bits->f32 (ics-gpu-attn-layer-info-scale-u32 ly))))
                  (set! acc (cons (vector idx keys-f32 q-f32 scale q-grp) acc)))))))))))

;; Model-blind live Metal 3 Two-Stage Pyramidal-to-Thermodynamic Silicon audit
;; over ALL auto-discovered global attention layers (`swa-win == 0`, excluding SWA & GDN,
;; `TwoStageThermodynamicSiliconRoutingSafety.lean` + `CentroidProxyStageOneRankingSafety.lean`).
;; Strictly read-only telemetry — NEVER alters the primary `0-ULP` decode output!
(def (epistemic-chat-ics-live-thermodynamic-audit!
       (bridge : epistemic-chat-ics-bridge)
       (live-positions : :fixnum)
       (top-m : :fixnum)
       routing-track: (routing-track +ics-routing-star-causal-routed-top-m+)
       score-mode: (score-mode +ics-stage-one-score-upper-bound+)
       ucb-beta: (ucb-beta 0.15)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)) => epistemic-chat-ics-thermo-audit
  (let ((snaps (%capture-global-layer-snapshots bridge live-positions)))
    (%eval-thermo-audit-over-snapshots
      (if (null? snaps) 0 live-positions)
      snaps routing-track top-m score-mode ucb-beta pin-sink? pin-recent?)))

;; Multi-configuration A/B sweep over a single captured live Metal 3 pyramidal snapshot
;; (`specs` is a list of `(list routing-track top-m score-mode ucb-beta)`).
;; Builds each global layer's 3-level pyramid ONCE for exact apple-to-apple A/B parity!
(def (epistemic-chat-ics-live-thermodynamic-sweep!
       (bridge : epistemic-chat-ics-bridge)
       (live-positions : :fixnum)
       (specs : :list)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)) => :list
  (let ((snaps (%capture-global-layer-snapshots bridge live-positions)))
    (map (lambda (sp)
           (%eval-thermo-audit-over-snapshots
             (if (null? snaps) 0 live-positions)
             snaps
             (list-ref sp 0)
             (list-ref sp 1)
             (list-ref sp 2)
             (list-ref sp 3)
             pin-sink? pin-recent?))
         specs)))

;; Single-snapshot Cross-Layer Water-Filling + GQA Group Max + Thought-Graph-AST
;; Causal Anchor A/B sweep (`CrossLayerBudgetAndCausalAnchorSafety.lean`).
;; Delegates evaluation cleanly to SSOT `ics-eval-waterfilling-sweep-over-snapshots`.
(def (epistemic-chat-ics-live-waterfilling-sweep!
       (bridge : epistemic-chat-ics-bridge)
       (live-positions : :fixnum)
       (specs : :list)
       pin-sink?: (pin-sink? #t)
       pin-recent?: (pin-recent? #t)) => :list
  (ics-eval-waterfilling-sweep-over-snapshots
    live-positions
    (%capture-global-layer-snapshots bridge live-positions)
    (epistemic-chat-ics-snapshot bridge)
    specs
    pin-sink?: pin-sink?
    pin-recent?: pin-recent?))

;; Execute F9 Dual-Channel Graph Jump (`ISO GQL` U `Pyramidal` + `SCC=0` `RESONATED_WITH`
;; writeback) atomically on the bridge's SSOT `org-context-snapshot`.
(def (epistemic-chat-ics-dual-jump!
       (bridge : epistemic-chat-ics-bridge)
       (query : gql-jump-query)) => gql-jump-plan
  (using (b bridge :- epistemic-chat-ics-bridge)
    (let loop ()
      (let* ((old (atomic-box-ref b.state-box (memory-order acquire)))
             (pl  (org-gql-execute-dual-channel-jump
                    (epistemic-chat-ics-state-snap old) query b.budget))
             (nxt (make-epistemic-chat-ics-state
                    (gql-jump-plan-updated-snapshot pl)
                    (epistemic-chat-ics-state-packstore old)
                    (epistemic-chat-ics-state-tail-id old)
                    (epistemic-chat-ics-state-turn-seq old)
                    (epistemic-chat-ics-state-retracted-atoms old)
                    (epistemic-chat-ics-state-last-audit old))))
        (if (eq? (atomic-box-compare-and-swap! b.state-box old nxt
                                               (memory-order acquire-release))
                 old)
          pl
          (loop))))))

;; Evaluate F12 Hot-Turn R1/AST Trigger under SSOT `Proposer != Endorser`.
(def (epistemic-chat-ics-endorse-trigger!
       (bridge : epistemic-chat-ics-bridge)
       (proposal : hot-r1-trigger-proposal))
  (using (b bridge :- epistemic-chat-ics-bridge)
    (let loop ()
      (let ((old (atomic-box-ref b.state-box (memory-order acquire))))
        (let-values (((ok? why nxt-snap)
                      (org-gql-endorse-hot-trigger-proposal
                        (epistemic-chat-ics-state-snap old) proposal)))
          (let ((nxt (make-epistemic-chat-ics-state
                       nxt-snap
                       (epistemic-chat-ics-state-packstore old)
                       (epistemic-chat-ics-state-tail-id old)
                       (epistemic-chat-ics-state-turn-seq old)
                       (epistemic-chat-ics-state-retracted-atoms old)
                       (epistemic-chat-ics-state-last-audit old))))
            (if (eq? (atomic-box-compare-and-swap! b.state-box old nxt
                                                   (memory-order acquire-release))
                     old)
              (values ok? why)
              (loop))))))))

;; Execute a complete closed-loop live turn on `EpistemicChatSession.`:
;;   1. Real Metal 3 prefill (`epistemic-chat-begin-turn!`) + decode (`epistemic-chat-generate-turn!`)
;;   2. Lossless `OrgContext` x `C4` causal turn ingestion (`Root -> Q_t -> A_t`, `SCC=0`, `0` LLM calls)
;;   3. Live Metal 3 Hybrid Frequency-Split 3-Level Pyramidal audit on global layers (`0` false skips)
;;   4. Wait-free CAS-COW `ContextDecodeResonanceBus` step + F9 Dual-Channel Jump (`RESONATED_WITH`)
;; Strictly preserves primary `0-ULP` decode output bit-for-bit (`Theorem 6`).
(def (epistemic-chat-ics-run-turn!
       (bridge : epistemic-chat-ics-bridge)
       (prompt-text : :string)
       (max-tokens : :fixnum)
       sys-prompt: (sys-prompt #f)
       parent-id: (parent-id-opt #f)
       append-turn?: (append-turn? #f)
       enable-thinking?: (enable-thinking? #f)
       audit-silicon?: (audit-silicon? #t)) => epistemic-chat-ics-turn-report
  (using (b bridge :- epistemic-chat-ics-bridge)
    (unless (epistemic-chat-driver? b.chat-drv-opt)
      (error "epistemic-chat-ics-run-turn!: requires a live epistemic-chat-driver"))
    (let ((drv (:- b.chat-drv-opt epistemic-chat-driver))
          (think? (or enable-thinking? (not (not sys-prompt)))))
      (if (and append-turn? (pair? (epistemic-chat-driver-tape-ids drv)))
        (epistemic-chat-append-user-turn! drv prompt-text think?)
        (epistemic-chat-begin-turn! drv prompt-text think?))
      (let-values (((reply-text reply-ids dec-ms nan-cnt)
                    (epistemic-chat-generate-turn! drv max-tokens)))
        (let-values (((tseq qid aid)
                      (epistemic-chat-ics-ingest-turn! bridge prompt-text reply-text
                                                       parent-id: parent-id-opt)))
          (let* ((lpos    (fxmax 1 (length (epistemic-chat-driver-tape-ids drv))))
                 (audit   (if audit-silicon?
                            (epistemic-chat-ics-live-pyramidal-audit! bridge lpos)
                            #f))
                 (heat    (if (and audit (fx> (epistemic-chat-ics-silicon-audit-total-blocks audit) 0))
                            (fxmin 100
                              (fxquotient
                                (fx* 100 (epistemic-chat-ics-silicon-audit-hybrid-surviving audit))
                                (epistemic-chat-ics-silicon-audit-total-blocks audit)))
                            50))
                 (rdec    (ics-resonance-bus-step! b.bus aid heat 100 1000))
                 (jump-pl (epistemic-chat-ics-dual-jump!
                            bridge
                            (gql-jump-query (list "root" qid) '* 2 '() 0.0 0.0 'star-causal-routed-top-m)))
                 (snap    (epistemic-chat-ics-snapshot bridge)))
            (make-epistemic-chat-ics-turn-report
              tseq qid aid reply-text reply-ids dec-ms nan-cnt
              (org-snapshot-scc-zero? snap)
              (org-snapshot-total-bytes snap)
              b.extra-llm-calls
              (ics-resonance-decision-action rdec)
              (ics-resonance-decision-next-tier rdec)
              audit
              jump-pl)))))))

(def (epistemic-chat-ics-attach-super-topm!
       (bridge : epistemic-chat-ics-bridge)
       routing-track:      (track : :symbol := 'star-causal-routed-top-m)
       base-top-m:         (base-m : :fixnum := 16)
       tau-l1:             (tau-l1 : :flonum := 1.20)
       ucb-beta:           (ucb-beta : :flonum := 0.15)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       waterfill-interval: (wf-int : :fixnum := 16))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (and (epistemic-chat-driver? drv)
         (epistemic-chat-attach-super-topm!
           (:- drv epistemic-chat-driver)
           routing-track: track base-top-m: base-m
           tau-l1: tau-l1 ucb-beta: ucb-beta
           auto-sublinear?: auto-sub? waterfill-interval: wf-int))))

(def (epistemic-chat-ics-detach-super-topm! (bridge : epistemic-chat-ics-bridge)) => :void
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (when (epistemic-chat-driver? drv)
      (epistemic-chat-detach-super-topm! (:- drv epistemic-chat-driver))))
  (void))

(def (epistemic-chat-ics-super-topm-stats (bridge : epistemic-chat-ics-bridge))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (and (epistemic-chat-driver? drv)
         (epistemic-chat-super-topm-stats (:- drv epistemic-chat-driver)))))

(def (epistemic-chat-ics-stats (bridge : epistemic-chat-ics-bridge)) => :list
  (using (b bridge :- epistemic-chat-ics-bridge)
    (let* ((st     (atomic-box-ref b.state-box (memory-order acquire)))
           (snap   (epistemic-chat-ics-state-snap st))
           (pack   (epistemic-chat-ics-state-packstore st))
           (hbytes (org-snapshot-total-bytes snap))
           (pbytes (org-packstore-total-bytes pack))
           (topo   b.topology-opt)
           (aud    (epistemic-chat-ics-state-last-audit st)))
      `((turns               . ,(epistemic-chat-ics-state-turn-seq st))
        (tail-id             . ,(epistemic-chat-ics-state-tail-id st))
        (extra-llm-calls     . ,b.extra-llm-calls)
        (atom-count          . ,(org-snapshot-atom-count snap))
        (edge-count          . ,(org-snapshot-edge-count snap))
        (durable-bytes       . ,hbytes)
        (packstore-count     . ,(org-packstore-count pack))
        (packstore-bytes     . ,pbytes)
        (total-durable-bytes . ,(fx+ hbytes pbytes))
        (retracted-atoms     . ,(epistemic-chat-ics-state-retracted-atoms st))
        (scc-zero?           . ,(org-snapshot-scc-zero? snap))
        (snapshot-epoch      . ,(org-context-snapshot-epoch snap))
        (topology            . ,(and (ics-gpu-topology? topo)
                                     (let ((t (:- topo ics-gpu-topology)))
                                       `((n-swa    . ,(ics-gpu-topology-n-swa-layers t))
                                         (swa-win  . ,(ics-gpu-topology-swa-window t))
                                         (n-global . ,(ics-gpu-topology-n-global-layers t))
                                         (n-gdn    . ,(ics-gpu-topology-n-gdn-layers t))
                                         (has-gdn? . ,(ics-gpu-topology-has-gdn-layers? t))))))
        (last-audit          . ,aud)
        (resonance           . ,(ics-resonance-bus-telemetry b.bus))))))

(.def (EpistemicChatIcsBridge. self [AlgorithmEngineBase.])
  feature-name:        'residency-epistemic-chat-ics-closed-loop-bridge
  implementation-name: 'ssot-org-context-metal-pyramidal-resonance-bridge
  zero-ulp-exact?:     #t
  zero-llm-indexing?:  #t
  open:                open-epistemic-chat-ics-bridge
  packstore:           epistemic-chat-ics-packstore
  ingest-turn!:        epistemic-chat-ics-ingest-turn!
  demote-cold!:        epistemic-chat-ics-demote-cold!
  recall-cold!:        epistemic-chat-ics-recall-cold!
  retract-causal-cone!: epistemic-chat-ics-retract-causal-cone!
  live-audit!:         epistemic-chat-ics-live-pyramidal-audit!
  live-thermo-audit!:  epistemic-chat-ics-live-thermodynamic-audit!
  live-thermo-sweep!:  epistemic-chat-ics-live-thermodynamic-sweep!
  live-waterfill-sweep!: epistemic-chat-ics-live-waterfilling-sweep!
  dual-jump!:          epistemic-chat-ics-dual-jump!
  endorse-trigger!:    epistemic-chat-ics-endorse-trigger!
  run-turn!:           epistemic-chat-ics-run-turn!
  attach-super-topm!:  epistemic-chat-ics-attach-super-topm!
  detach-super-topm!:  epistemic-chat-ics-detach-super-topm!
  super-topm-stats:    epistemic-chat-ics-super-topm-stats
  stats:               epistemic-chat-ics-stats)
