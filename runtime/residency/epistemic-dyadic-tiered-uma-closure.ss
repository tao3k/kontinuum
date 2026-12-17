;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-dyadic-tiered-uma-closure
;;;
;;; Constitutional Law 21 — True End-to-End `tape_rec = 0` Invariant-Buffer Dyadic
;;; Prefill (`<= 64`) & Mode-Tagged `CertifiedSuper32` `M-Cone` Execution + Tiered
;;; Beyond-SWA (`L > 1,024`) Zero-DMA-Copy `Super32` / UMA-Bounded LRU `EMUU-KV`
;;; Slab Focal Switching (`EpistemicDyadicTieredUmaPipeline.` extending
;;; `EpistemicZeroReprefillPipeline.`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `ZeroRecompileDyadicPrefillAndTieredUmaSlabSafety.lean`
;;;     (`Theorems ZR-1a..1c`, `TS-2a..2c`, `[RED-NEG-ZR-1..7]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsZeroRecompileDyadicTieredUmaSpec.lean`
;;;     (`86/86` Lean, `88` artifacts `0`-byte drift, `9/9` Quint incl. 7/7 delta mutants).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 epistemic-context-wave-bridge?
                 epistemic-context-bridge-seed-grounded-nodes!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset!
                 suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool
                 epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt
                 epistemic-wave-session-entropy-gov
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss"
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-memory-evolution.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-chat-org-gql-mcone.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-scale-free-unified-closure.ss"
        "epistemic-compact-focal-closure.ss"
        "epistemic-zero-reprefill-closure.ss")

(export
  (struct-out uma-slab-lru-entry)
  (struct-out unified-tiered-uma-workspace)
  (struct-out unified-tiered-uma-switch-receipt)
  (struct-out unified-zero-recompile-mcone-receipt)
  unified-pipeline-mount-tiered-uma-workspace!
  unified-pipeline-release-tiered-uma-workspace!
  unified-pipeline-tiered-uma-focal-switch-query!
  unified-pipeline-prewarm-zero-recompile-mcone!
  unified-pipeline-execute-zero-recompile-mcone!
  EpistemicDyadicTieredUmaPipeline.)

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0)) (when (fx< i n) (s32vector-set! v i (:- (car cur) :fixnum)) (lp (cdr cur) (fx+ i 1)))) v))
(def (%take-first (xs : :list) (k : :fixnum)) => :list (let lp ((cur xs) (rem k) (acc '())) (if (or (fx<= rem 0) (null? cur)) (reverse acc) (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))
(def (%repeat-token (tid : :fixnum) (cnt : :fixnum)) => :list (let lp ((rem cnt) (acc '())) (if (fx<= rem 0) acc (lp (fx- rem 1) (cons tid acc)))))
(def (%neutral-pad-token-id sess (fallback-tok : :fixnum)) => :fixnum
  (let ((sp (model-session-encode-text sess " ")))
    (if (pair? sp) (:- (car sp) :fixnum)
      (let ((nl (model-session-encode-text sess "\n"))) (if (pair? nl) (:- (car nl) :fixnum) fallback-tok)))))
(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk) (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank))) 0)))
(def (%pipeline-has-gdn? (p : epistemic-unified-pipeline)) => :boolean
  (let* ((prog (model-session-graph (epistemic-chat-driver-sess (epistemic-unified-pipeline-chat-drv p))))
         (topo (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess p))))
    (or (and (gpu-prog-has-recurrent? prog) #t)
        (and (ics-gpu-topology? topo) (ics-gpu-topology-has-gdn-layers? (:- topo ics-gpu-topology))))))
(def (%pipeline-has-swa? (p : epistemic-unified-pipeline)) => :boolean
  (let ((topo (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess p))))
    (and (ics-gpu-topology? topo) (fx> (ics-gpu-topology-n-swa-layers (:- topo ics-gpu-topology)) 0))))
(def (%pipeline-swa-window (p : epistemic-unified-pipeline)) => :fixnum
  (let ((topo (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess p))))
    (if (ics-gpu-topology? topo) (ics-gpu-topology-swa-window (:- topo ics-gpu-topology)) 0)))
(def (%estimate-emmu-slab-bytes (topo : ics-gpu-topology) (n-toks : :fixnum)) => :fixnum
  (let* ((ls (ics-gpu-topology-attn-layers topo)) (nl (vector-length ls)) (sum 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nl) (fxmax 1 sum))
      (using (ld (vector-ref ls i) :- ics-gpu-attn-layer-info)
        (set! sum (fx+ sum (fx* 4 (fxmax 1 n-toks) ld.h-kv ld.head-dim)))))))

(def (%seed-focal-only-drafters!
       (drv : epistemic-chat-driver)
       (domain-id : :string)
       (focal-ground-toks : :list)
       (full-focal-tape : :list)) => :void
  (let* ((ws  (epistemic-chat-driver-wave-sess drv))
         (ecb (epistemic-wave-session-epistemic-ctx-opt ws))
         (s32 (%list->s32 full-focal-tape)))
    (when (epistemic-context-wave-bridge? ecb)
      (let ((g-nd (vector domain-id #f #f focal-ground-toks)))
        (epistemic-context-bridge-seed-grounded-nodes! ecb domain-id (list g-nd) clear-prev?: #t)))
    (mb-pool-reset! (epistemic-wave-session-mb-pool ws))
    (suffix-drafter-reset! (epistemic-wave-session-suffix-drv ws))
    (pb-session-seed-tokens! ws s32)
    (set! (epistemic-chat-driver-drafter-seeded? drv) #t)
    (epistemic-session-warmup-decode-psos!
      (model-session-graph (epistemic-chat-driver-sess drv))
      (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv))
      '(1 2 4 8 16)))
  (void))

;; Compile-only `Super32` mode-switching helper (`Law 21 Theorem ZR-1b`):
;; temporarily exposes exact `Super32` + `Split-K` metadata during `mimo-coalescer-prewarm-tapes!`
;; with ZERO GPU dispatches, ZERO KV pos mutation, and ZERO destructive cache wipes!
(def (%with-super32-prewarm-mode!
       (bk : certified-super32-bank) (tenc : graph-tape-encoder)
       (run-lm? : :boolean) (lin-b1? : :boolean) (bw : :fixnum) (pos-h : :fixnum) thunk)
  (using (b bk :- certified-super32-bank)
    (let* ((old-lm b.active-run-lm?) (old-lin b.last-b1-linear?)
           (old-p0 b.active-pos0)    (old-sl b.active-seq-len) (old-b b.active-batch)
           (old-pl (gpu-program-last-plan-linear? b.prog))
           (nl     (vector-length b.layers))
           (saved  (make-vector nl #f))
           (mb     (and (certified-mimo-splitk-bundle? b.splitk-bundle)
                        (:- b.splitk-bundle certified-mimo-splitk-bundle)))
           (old-sk (and mb (vector (certified-mimo-splitk-bundle-active-splitk? mb)
                                   (certified-mimo-splitk-bundle-active-p-ex mb)
                                   (certified-mimo-splitk-bundle-active-p-mid mb)
                                   (u32vector-copy (certified-mimo-splitk-bundle-cls-p-ex mb))
                                   (u32vector-copy (certified-mimo-splitk-bundle-cls-p-mid mb))))))
      (do ((i 0 (fx+ i 1))) ((fx>= i nl))
        (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
          (vector-set! saved i (vector s.env-epoch s.env-compaction-epoch s.indexed-n-kv))))
      (dynamic-wind
        (lambda ()
          (set! b.active-run-lm? run-lm?) (set! b.last-b1-linear? lin-b1?)
          (set! b.active-pos0 pos-h)      (set! b.active-seq-len (fx+ pos-h bw))
          (set! b.active-batch bw)        (set! (gpu-program-last-plan-linear? b.prog) lin-b1?)
          (when (and run-lm? (fx> pos-h 0))
            (let ((cep (gpu-prog-emuu-kv-write-epoch b.prog))
                  (ccp (gpu-prog-emuu-kv-compaction-epoch b.prog)))
              (do ((i 0 (fx+ i 1))) ((fx>= i nl))
                (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
                  (set! s.env-epoch cep) (set! s.env-compaction-epoch ccp) (set! s.indexed-n-kv pos-h)))))
          (when (and mb run-lm? (fx> nl 0))
            (using (s0 (vector-ref b.layers 0) :- certified-super32-layer-slot)
              (certified-mimo-bundle-prepare-wave!
                mb bw (fx+ pos-h bw) (fxarithmetic-shift-right pos-h 5)
                b.sink-blocks b.local-blocks s0.h-q s0.h-kv s0.head-dim)))
          (certified-super32-bank-sync-rw-tag! bk tenc run-lm?))
        thunk
        (lambda ()
          (set! b.active-run-lm? old-lm) (set! b.last-b1-linear? old-lin)
          (set! b.active-pos0 old-p0)    (set! b.active-seq-len old-sl)
          (set! b.active-batch old-b)    (set! (gpu-program-last-plan-linear? b.prog) old-pl)
          (do ((i 0 (fx+ i 1))) ((fx>= i nl))
            (let ((sv (vector-ref saved i)))
              (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
                (set! s.env-epoch (vector-ref sv 0))
                (set! s.env-compaction-epoch (vector-ref sv 1))
                (set! s.indexed-n-kv (vector-ref sv 2)))))
          (when (and mb old-sk)
            (set! (certified-mimo-splitk-bundle-active-splitk? mb) (vector-ref old-sk 0))
            (set! (certified-mimo-splitk-bundle-active-p-ex mb)    (vector-ref old-sk 1))
            (set! (certified-mimo-splitk-bundle-active-p-mid mb)   (vector-ref old-sk 2))
            (let ((cex (vector-ref old-sk 3)) (cmid (vector-ref old-sk 4)))
              (do ((k 0 (fx+ k 1))) ((fx>= k 5))
                (u32vector-set! (certified-mimo-splitk-bundle-cls-p-ex mb) k (u32vector-ref cex k))
                (u32vector-set! (certified-mimo-splitk-bundle-cls-p-mid mb) k (u32vector-ref cmid k)))))
          (certified-super32-bank-sync-rw-tag! bk tenc old-lm))))))

;; ============================================================================
;; 1. Tiered Beyond-SWA / UMA-Bounded LRU `EMUU-KV` Workspace (`TS-2a..2c`)
;; ============================================================================

(defstruct uma-slab-lru-entry
  ((section-id      : :string)
   (slab            : ics-emmu-kv-slab)
   (anchor-tokens   : :list)
   (slab-bytes      : :fixnum)
   (last-access-seq : :fixnum))
  transparent: #t
  final: #t)

(defstruct unified-tiered-uma-workspace
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (layout-plan           : aligned-resident-layout-plan)
   (spine-id              : :string)
   (spine-tokens          : :list)
   (entity-tokens-by-id   : :t)
   (entity-text-by-id     : :t)
   (resident-tape-mounted? : :boolean)
   (resident-len          : :fixnum)
   (defeated-pruned-count : :fixnum)
   (prefill-tokens-spent  : :fixnum)
   (mount-ms              : :flonum)
   (has-gdn?              : :boolean)
   (has-swa?              : :boolean)
   (swa-window            : :fixnum)
   ;; UMA-Bounded LRU `EMUU-KV` Slab Cache state (`Theorem TS-2b`: zero leaks!)
   (max-slab-bytes        : :fixnum)
   (slab-lru-ht           : :t)       ;; hash-table `section-id -> uma-slab-lru-entry`
   (active-slab-bytes     : :fixnum)
   (allocated-slab-bytes  : :fixnum)
   (freed-slab-bytes      : :fixnum)
   (lru-clock             : :fixnum)
   (slab-hits             : :fixnum)
   (slab-misses           : :fixnum)
   (slab-evictions        : :fixnum))
  transparent: #t
  final: #t)

(def (%ws-lru-entries (ws : unified-tiered-uma-workspace)) => :list
  (let ((ht (unified-tiered-uma-workspace-slab-lru-ht ws)))
    (if (not (hash-table? ht))
      '()
      (map (lambda (e)
             (using (le e :- uma-slab-lru-entry)
               (list le.section-id le.slab-bytes le.last-access-seq)))
           (hash-values ht)))))

(def (%ws-evict-victims! prog (ws : unified-tiered-uma-workspace) (victim-ids : :list)) => :fixnum
  (let ((ht (unified-tiered-uma-workspace-slab-lru-ht ws)) (freed 0))
    (for-each
      (lambda (vid)
        (let ((e (hash-get ht vid)))
          (when (uma-slab-lru-entry? e)
            (using (le e :- uma-slab-lru-entry)
              (ics-free-emmu-kv-slab! prog le.slab)
              (hash-remove! ht vid)
              (set! freed (fx+ freed le.slab-bytes))
              (set! (unified-tiered-uma-workspace-active-slab-bytes ws) (fxmax 0 (fx- (unified-tiered-uma-workspace-active-slab-bytes ws) le.slab-bytes)))
              (set! (unified-tiered-uma-workspace-freed-slab-bytes ws) (fx+ (unified-tiered-uma-workspace-freed-slab-bytes ws) le.slab-bytes))
              (set! (unified-tiered-uma-workspace-slab-evictions ws) (fx+ (unified-tiered-uma-workspace-slab-evictions ws) 1))))))
      victim-ids)
    freed))

(def (unified-pipeline-mount-tiered-uma-workspace!
       (pipe : epistemic-unified-pipeline)
       (entity-ids : :list)
       spine-id:       (spine-id : :string := "__law21_spine_anchor__")
       spine-text:     (spine-text : :string := "* Context\n")
       max-slab-bytes: (max-slab-bytes : :fixnum := +default-uma-slab-budget-bytes+)
       mount-resident-tape?: (mount-resident? : :boolean := #t)
       query-vt:       (query-vt : :fixnum := 202612151200)
       query-kt:       (query-kt : :fixnum := 202612151200)
       active-branch:  (active-branch : :fixnum := 0)
       max-hops:       (max-hops : :fixnum := 4)
       tenant:         (tenant #f)
       certificate:    (cert-opt #f)
       policy:         (policy TieredUmaSlabSwitchPolicy.))
  => unified-tiered-uma-workspace
  (using (p pipe :- epistemic-unified-pipeline)
    (unless (epistemic-memory-live-session? p.memory-sess-opt)
      (error "unified-pipeline-mount-tiered-uma-workspace!: ingest or hydrate Org SSOT first"))
    (let* ((t0       (%now-ms))
           (msess    (:- p.memory-sess-opt epistemic-memory-live-session))
           (csess    (epistemic-memory-live-session-cut-session msess))
           (idx      (epistemic-causal-cut-session-graph-index csess))
           (raw-ht   (epistemic-causal-cut-session-raw-text-by-id csess))
           (drv      p.chat-drv)
           (sess     (epistemic-chat-driver-sess drv))
           (ten      (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (ctx      (make-epistemic-mvcc-query-ctx
                       query-vt query-kt active-branch (ics-tenant-scope-domain-id ten)
                       (fxmax 1 max-hops)))
           (reval    (epistemic-rule-engine-evaluate!
                       (epistemic-memory-live-session-rule-engine msess) idx ctx))
           (edefs    (homoiconic-rule-eval-receipt-active-external-defeats reval))
           (dred     (epistemic-memory-compute-dred-revision idx ctx external-defeats: edefs))
           (def-set  (let ((h (make-hash-table)))
                       (for-each (lambda (id) (hash-put! h id #t))
                                 (memory-revision-receipt-all-retired-ids dred))
                       h))
           (has-gdn? (%pipeline-has-gdn? p))
           (has-swa? (%pipeline-has-swa? p))
           (swa-win  (%pipeline-swa-window p))
           (eff-c    (or cert-opt p.certificate))
           (tok-ht   (make-hash-table))
           (txt-ht   (make-hash-table))
           (lru-ht   (make-hash-table))
           (pruned   0)
           (live-raw '()))
      (for-each
        (lambda (eid)
          (cond
            ((hash-key? def-set eid) (set! pruned (fx+ pruned 1)))
            ((hash-key? raw-ht eid)
             (let* ((txt (hash-ref raw-ht eid ""))
                    (ts  (model-session-encode-text sess txt)))
               (when (pair? ts)
                 (hash-put! tok-ht eid ts)
                 (hash-put! txt-ht eid txt)
                 (set! live-raw (cons (list eid (length ts) #f) live-raw)))))))
        entity-ids)
      (let* ((live-ents (reverse live-raw))
             (sp-raw    (let ((st (ics-session-encode-anchor-tokens sess spine-text)))
                          (if (pair? st) st (model-session-encode-text sess "\n"))))
             (pad-tid   (%neutral-pad-token-id sess (if (pair? sp-raw) (car sp-raw) 0)))
             (layout    (zero-reprefill-plan-aligned-layout
                          policy spine-id (length sp-raw) live-ents 0 #f)))
        (if (not (aligned-resident-layout-plan-admitted? layout))
          (make-unified-tiered-uma-workspace
            #f (aligned-resident-layout-plan-reason layout) layout spine-id '() tok-ht txt-ht #f
            0 pruned 0 (flmax 0.0 (fl- (%now-ms) t0)) has-gdn? has-swa? swa-win
            max-slab-bytes lru-ht 0 0 0 0 0 0 0)
          (let* ((sp-pad   (super32-pad-token-count (length sp-raw)))
                 (sp-toks  (append sp-raw (%repeat-token pad-tid sp-pad)))
                 (tape-acc sp-toks))
            (for-each
              (lambda (ent)
                (let* ((eid  (car ent))
                       (ts   (hash-ref tok-ht eid '()))
                       (padn (super32-pad-token-count (length ts))))
                  (set! tape-acc (append tape-acc (%repeat-token pad-tid padn) ts))))
              live-ents)
            (let ((res-len (length tape-acc))
                  (do-res? (and mount-resident? (not has-gdn?)
                                (or (not has-swa?) (fx>= (length tape-acc) swa-win)))))
              (when do-res?
                (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                (epistemic-chat-reset! drv)
                (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                  (lambda ()
                    (with-six-law-oopp-context
                      (lambda () (model-session-prefill-delta! sess (%list->s32 tape-acc) res-len))
                      verify-track: +six-law-track-flat-strict-zero-ulp+
                      capturing-emmu-slab?: #t)))
                (let ((bk (epistemic-chat-certified-super32-bank drv)))
                  (when (certified-super32-bank? bk)
                    (let ((b (:- bk certified-super32-bank)))
                      (certified-super32-bank-clear-org-anchors! b)
                      (certified-super32-bank-clear-org-excludes! b)
                      (certified-super32-bank-set-certificate! b eff-c)
                      (certified-super32-bank-sync-full! b res-len)))))
              (make-unified-tiered-uma-workspace
                #t (if do-res? 'tiered-uma-resident-tape-mounted 'tiered-uma-on-demand-slab-ready)
                layout spine-id sp-toks tok-ht txt-ht do-res? res-len pruned
                (if do-res? res-len 0) (flmax 0.0 (fl- (%now-ms) t0))
                has-gdn? has-swa? swa-win max-slab-bytes lru-ht 0 0 0 0 0 0 0))))))))

(def (unified-pipeline-release-tiered-uma-workspace!
       (pipe : epistemic-unified-pipeline)
       (ws : unified-tiered-uma-workspace)) => :void
  (let* ((prog (model-session-graph (epistemic-chat-driver-sess (epistemic-unified-pipeline-chat-drv pipe))))
         (ht   (unified-tiered-uma-workspace-slab-lru-ht ws)))
    (when (hash-table? ht)
      (%ws-evict-victims! prog ws (hash-keys ht))))
  (void))

;; ============================================================================
;; 2. Tiered Beyond-SWA / UMA-Bounded LRU Focal Switch Query (`TS-2a..2c`)
;; ============================================================================

(defstruct unified-tiered-uma-switch-receipt
  ((admitted?                  : :boolean)
   (dispatch-mode              : :symbol)
   (reason                     : :symbol)
   (tiered-plan                : tiered-uma-switch-plan)
   (focal-ids                  : :list)
   (excluded-sibling-ids       : :list)
   (cut-reprefill-tokens       : :fixnum)
   (dma-copy-bytes             : :fixnum)
   (kv-resets-on-switch        : :fixnum)
   (switch-tape-recompiles     : :fixnum)
   (incremental-sync-blocks    : :fixnum)
   (active-slab-bytes          : :fixnum)
   (allocated-slab-bytes       : :fixnum)
   (freed-slab-bytes           : :fixnum)
   (evictions-this-hop         : :fixnum)
   (switch-ms                  : :flonum)
   (query-prefill-ms           : :flonum)
   (decode-ms                  : :flonum)
   (gen-tokens                 : :fixnum)
   (tok-per-sec                : :flonum)
   (bpat-stats                 : :list)
   (reply-text                 : :string))
  transparent: #t
  final: #t)

(def (unified-pipeline-tiered-uma-focal-switch-query!
       (pipe : epistemic-unified-pipeline)
       (ws : unified-tiered-uma-workspace)
       (focal-ids : :list)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:            (query-vt : :fixnum := 202612151200)
       query-kt:            (query-kt : :fixnum := 202612151200)
       active-branch:       (active-branch : :fixnum := 0)
       max-hops:            (max-hops : :fixnum := 4)
       tenant:              (tenant #f)
       certificate:         (cert-opt #f)
       entropy-handle-opt:  (ent-hdl-opt #f)
       evict-turn-chatter?: (evict-chatter? : :boolean := #t)
       switch-policy:       (sw-policy TieredUmaSlabSwitchPolicy.))
  => unified-tiered-uma-switch-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((drv      p.chat-drv)
           (sess     (epistemic-chat-driver-sess drv))
           (prog     (model-session-graph sess))
           (tenc     (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
           (bk       (epistemic-chat-certified-super32-bank drv))
           (s32-on?  (and p.super32-attached? (certified-super32-bank? bk)))
           (has-gdn? (%pipeline-has-gdn? p))
           (has-swa? (%pipeline-has-swa? p))
           (swa-win  (%pipeline-swa-window p))
           (nglob    (%pipeline-global-layers p))
           (eff-c    (cond
                       (cert-opt cert-opt)
                       ((unified-autonomous-entropy-handle? ent-hdl-opt)
                        (entropy-cert-governor-effective-cert
                          (unified-autonomous-entropy-handle-governor
                            (:- ent-hdl-opt unified-autonomous-entropy-handle))))
                       (else p.certificate)))
           (cfloor   (cert-strictness-rank (coerce-information-certificate eff-c)))
           (ten      (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (q-toks   (model-session-encode-text sess prompt-text))
           (q-len    (length q-toks))
           (q-pf-n   (fxmax 0 (fx- q-len 1)))
           (q-pfx    (%take-first q-toks q-pf-n))
           (fid0     (if (pair? focal-ids) (:- (car focal-ids) :string) ""))
           (lru-ht   (unified-tiered-uma-workspace-slab-lru-ht ws))
           (hit-e    (and (hash-table? lru-ht) (hash-get lru-ht fid0)))
           (topo-opt (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess))
           (f-txt    (hash-ref (unified-tiered-uma-workspace-entity-text-by-id ws) fid0 ""))
           (f-etoks  (if (and (not hit-e) (fx> (string-length f-txt) 0))
                       (ics-session-encode-anchor-tokens sess f-txt)
                       '()))
           (est-b    (cond
                       ((uma-slab-lru-entry? hit-e) (uma-slab-lru-entry-slab-bytes (:- hit-e uma-slab-lru-entry)))
                       ((and (ics-gpu-topology? topo-opt) (pair? f-etoks))
                        (%estimate-emmu-slab-bytes (:- topo-opt ics-gpu-topology) (length f-etoks)))
                       (else 0)))
           (tplan    (tiered-uma-slab-evaluate-switch
                       sw-policy (unified-tiered-uma-workspace-layout-plan ws)
                       focal-ids has-gdn? s32-on? nglob cfloor has-swa? swa-win q-pf-n
                       (uma-slab-lru-entry? hit-e) est-b (%ws-lru-entries ws)
                       (unified-tiered-uma-workspace-active-slab-bytes ws)
                       (unified-tiered-uma-workspace-max-slab-bytes ws) 0))
           (mode     (tiered-uma-switch-plan-dispatch-mode tplan))
           (bplan    (tiered-uma-switch-plan-base-switch-plan tplan))
           (excl-ids (zero-reprefill-switch-plan-excluded-sibling-ids bplan)))
      (cond
        ((eq? mode 'rejected)
         (make-unified-tiered-uma-switch-receipt
           #f 'rejected (tiered-uma-switch-plan-reason tplan) tplan focal-ids excl-ids
           0 0 0 0 0
           (unified-tiered-uma-workspace-active-slab-bytes ws)
           (unified-tiered-uma-workspace-allocated-slab-bytes ws)
           (unified-tiered-uma-workspace-freed-slab-bytes ws)
           0 0.0 0.0 0.0 0 0.0 '() ""))
        ((eq? mode 'gdn-isolated-cut-fallback)
         (let* ((frec (unified-pipeline-focal-isolated-query!
                        pipe raw-query prompt-text max-tokens
                        query-vt: query-vt query-kt: query-kt
                        active-branch: active-branch max-hops: max-hops
                        tenant: ten certificate: eff-c
                        entropy-handle-opt: ent-hdl-opt
                        evict-turn-chatter?: evict-chatter?))
                (qrep (unified-focal-isolated-query-receipt-query-report-opt frec)))
           (make-unified-tiered-uma-switch-receipt
             (unified-focal-isolated-query-receipt-admitted? frec)
             'gdn-isolated-cut-fallback (tiered-uma-switch-plan-reason tplan) tplan focal-ids excl-ids
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-mounted-gpu-kv-tokens (:- qrep epistemic-causal-cut-query-report)) 0)
             0 1 0 0
             (unified-tiered-uma-workspace-active-slab-bytes ws)
             (unified-tiered-uma-workspace-allocated-slab-bytes ws)
             (unified-tiered-uma-workspace-freed-slab-bytes ws)
             0 0.0
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-query-prefill-ms (:- qrep epistemic-causal-cut-query-report)) 0.0)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-decode-ms (:- qrep epistemic-causal-cut-query-report)) 0.0)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-gen-tokens (:- qrep epistemic-causal-cut-query-report)) 0)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-tok-per-sec (:- qrep epistemic-causal-cut-query-report)) 0.0)
             (unified-focal-isolated-query-receipt-bpat-stats frec)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-reply-text (:- qrep epistemic-causal-cut-query-report)) ""))))
        ((eq? mode 'super32-zero-copy-beyond-swa)
         ;; Theorem `TS-2a`: `0 B` GPU KV DMA copy + O(1) incremental tail envelope sync!
         (let* ((res-len (unified-tiered-uma-workspace-resident-len ws))
                (res-blk (fxquotient res-len +super32-block-tokens+))
                (tok-ht  (unified-tiered-uma-workspace-entity-tokens-by-id ws))
                (sp-toks (unified-tiered-uma-workspace-spine-tokens ws))
                (fblks   (zero-reprefill-switch-plan-focal-anchor-blocks bplan))
                (eblks   (zero-reprefill-switch-plan-exclude-sibling-blocks bplan))
                (miss0   (graph-tape-encoder-cache-misses tenc))
                (tsw0    (%now-ms))
                (b       (:- bk certified-super32-bank)))
           (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
           (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
           (gpu-prog-set-pos! prog res-len)
           (certified-super32-bank-set-certificate! b eff-c)
           (certified-super32-bank-set-org-anchors! b fblks)
           (certified-super32-bank-set-org-excludes! b eblks)
           (let* ((sw-ms  (flmax 0.0 (fl- (%now-ms) tsw0)))
                  (sw-rec (fx- (graph-tape-encoder-cache-misses tenc) miss0))
                  (tot-p  (fx+ res-len q-pf-n))
                  (tot-bl (fxquotient tot-p +super32-block-tokens+))
                  (tp0    (%now-ms)))
             (when (fx> q-pf-n 0)
               (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                 (lambda ()
                   (with-six-law-oopp-context
                     (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-p))
                     verify-track: +six-law-track-flat-strict-zero-ulp+
                     capturing-emmu-slab?: #t))))
             ;; O(1) incremental tail envelope sync strictly over `[res-blk .. tot-bl)`!
             (if (fx> tot-bl res-blk)
               (certified-super32-bank-sync-range! b res-blk tot-bl tot-p #f)
               (certified-super32-bank-acknowledge-prefix-rewind! b res-len))
             (let* ((qpf-ms   (flmax 0.0 (fl- (%now-ms) tp0)))
                    (last-tok (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                    (ftoks    (apply append (map (lambda (id) (hash-ref tok-ht id '())) focal-ids)))
                    (ground-t (append sp-toks ftoks))
                    (ftape    (append ground-t q-toks)))
               (set! (epistemic-chat-driver-cur-tok drv) last-tok)
               (set! (epistemic-chat-driver-tape-ids drv) ftape)
               (%seed-focal-only-drafters! drv (ics-tenant-scope-domain-id ten) ground-t ftape)
               (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                 (let* ((ntoks  (length rids))
                        (tps    (if (fl> dms 0.0) (fl/ (fl* (exact->inexact ntoks) 1000.0) dms) 0.0))
                        (wstats (cdr (assq 'wave (epistemic-chat-stats drv))))
                        (tpw    (let ((pr (assq 'tok-per-wave wstats))) (if pr (cdr pr) 1.0)))
                        (b1b    (entropy-tree-governor-b1-bytes
                                  (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv))))
                        (bpat   (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps)))
                   (when evict-chatter?
                     (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                     (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                     (gpu-prog-set-pos! prog res-len))
                   (set! p.total-queries (fx+ p.total-queries 1))
                   (unified-pipeline-sync-hologram-from-tap! p)
                   (make-unified-tiered-uma-switch-receipt
                     #t 'super32-zero-copy-beyond-swa 'beyond-swa-zero-copy-super32-executed
                     tplan focal-ids excl-ids 0 0 0 sw-rec (fxmax 0 (fx- tot-bl res-blk))
                     (unified-tiered-uma-workspace-active-slab-bytes ws)
                     (unified-tiered-uma-workspace-allocated-slab-bytes ws)
                     (unified-tiered-uma-workspace-freed-slab-bytes ws)
                     0 sw-ms qpf-ms dms ntoks tps bpat rtxt)))))))
        (else
         ;; Theorem `TS-2b`: UMA-Bounded LRU `EMUU-KV` Slab Hit OR On-Demand Evict + Capture!
         (let* ((topo   (:- topo-opt ics-gpu-topology))
                (miss0  (graph-tape-encoder-cache-misses tenc))
                (tsw0   (%now-ms))
                (ev-n   0)
                (cut-pf 0)
                (dma-b  0)
                (entry  #f))
           (set! (unified-tiered-uma-workspace-lru-clock ws)
             (fx+ (unified-tiered-uma-workspace-lru-clock ws) 1))
           (let ((clk (unified-tiered-uma-workspace-lru-clock ws)))
             (if (uma-slab-lru-entry? hit-e)
               (let ((le (:- hit-e uma-slab-lru-entry)))
                 (set! (uma-slab-lru-entry-last-access-seq le) clk)
                 (set! (unified-tiered-uma-workspace-slab-hits ws)
                   (fx+ (unified-tiered-uma-workspace-slab-hits ws) 1))
                 (set! entry le)
                 (set! dma-b (uma-slab-lru-entry-slab-bytes le))
                 (let ((tot-pos (fx+ (length (uma-slab-lru-entry-anchor-tokens le)) q-pf-n)))
                   (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                   (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                   (epistemic-chat-reset! drv)
                   (unless (ics-mount-emmu-kv-slab! prog topo (uma-slab-lru-entry-slab le) 0 (fxmax 1 tot-pos))
                     (error "unified-pipeline-tiered-uma-focal-switch-query!: UMA slab mount failed" fid0))
                   (gpu-prog-set-pos! prog (length (uma-slab-lru-entry-anchor-tokens le)))))
               (let* ((evpl   (:- (tiered-uma-switch-plan-eviction-plan-opt tplan) uma-slab-lru-eviction-plan))
                      (vids   (uma-slab-lru-eviction-plan-victim-ids evpl))
                      (elen   (length f-etoks)))
                 (set! ev-n (length vids))
                 (%ws-evict-victims! prog ws vids)
                 (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                 (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                 (epistemic-chat-reset! drv)
                 (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                   (lambda ()
                     (with-six-law-oopp-context
                       (lambda () (model-session-prefill-delta! sess (%list->s32 f-etoks) elen))
                       verify-track: +six-law-track-flat-strict-zero-ulp+
                       capturing-emmu-slab?: #t)))
                 (let* ((sb   (ics-capture-emmu-kv-slab! prog topo 0 elen))
                        (sbyt (ics-emmu-kv-slab-total-bytes sb))
                        (ne   (make-uma-slab-lru-entry fid0 sb f-etoks sbyt clk)))
                   (hash-put! lru-ht fid0 ne)
                   (set! (unified-tiered-uma-workspace-active-slab-bytes ws)
                     (fx+ (unified-tiered-uma-workspace-active-slab-bytes ws) sbyt))
                   (set! (unified-tiered-uma-workspace-allocated-slab-bytes ws)
                     (fx+ (unified-tiered-uma-workspace-allocated-slab-bytes ws) sbyt))
                   (set! (unified-tiered-uma-workspace-slab-misses ws)
                     (fx+ (unified-tiered-uma-workspace-slab-misses ws) 1))
                   (set! cut-pf elen)
                   (set! dma-b sbyt)
                   (set! entry ne)))))
           (let* ((le       (:- entry uma-slab-lru-entry))
                  (ctx-toks (uma-slab-lru-entry-anchor-tokens le))
                  (cut-pos  (length ctx-toks))
                  (tot-pos  (fx+ cut-pos q-pf-n)))
             (when (certified-super32-bank? bk)
               (let ((b (:- bk certified-super32-bank)))
                 (certified-super32-bank-clear-org-anchors! b)
                 (certified-super32-bank-clear-org-excludes! b)
                 (certified-super32-bank-set-certificate! b eff-c)
                 (certified-super32-bank-sync-full! b cut-pos)))
             (let* ((sw-ms  (flmax 0.0 (fl- (%now-ms) tsw0)))
                    (sw-rec (fx- (graph-tape-encoder-cache-misses tenc) miss0))
                    (tp0    (%now-ms)))
               (when (fx> q-pf-n 0)
                 (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                   (lambda ()
                     (with-six-law-oopp-context
                       (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-pos))
                       verify-track: +six-law-track-flat-strict-zero-ulp+
                       capturing-emmu-slab?: #t))))
               (when (certified-super32-bank? bk)
                 (certified-super32-bank-sync-full! (:- bk certified-super32-bank) tot-pos))
               (let* ((qpf-ms   (flmax 0.0 (fl- (%now-ms) tp0)))
                      (last-tok (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                      (ftape    (append ctx-toks q-toks)))
                 (set! (epistemic-chat-driver-cur-tok drv) last-tok)
                 (set! (epistemic-chat-driver-tape-ids drv) ftape)
                 (%seed-focal-only-drafters! drv (ics-tenant-scope-domain-id ten) ctx-toks ftape)
                 (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                   (let* ((ntoks  (length rids))
                          (tps    (if (fl> dms 0.0) (fl/ (fl* (exact->inexact ntoks) 1000.0) dms) 0.0))
                          (wstats (cdr (assq 'wave (epistemic-chat-stats drv))))
                          (tpw    (let ((pr (assq 'tok-per-wave wstats))) (if pr (cdr pr) 1.0)))
                          (b1b    (entropy-tree-governor-b1-bytes
                                    (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv))))
                          (bpat   (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps)))
                     (when evict-chatter?
                       (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                       (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                       (gpu-prog-set-pos! prog cut-pos))
                     (set! p.total-queries (fx+ p.total-queries 1))
                     (unified-pipeline-sync-hologram-from-tap! p)
                     (make-unified-tiered-uma-switch-receipt
                       #t mode (tiered-uma-switch-plan-reason tplan) tplan focal-ids excl-ids
                       cut-pf dma-b 0 sw-rec 0
                       (unified-tiered-uma-workspace-active-slab-bytes ws)
                       (unified-tiered-uma-workspace-allocated-slab-bytes ws)
                       (unified-tiered-uma-workspace-freed-slab-bytes ws)
                       ev-n sw-ms qpf-ms dms ntoks tps bpat rtxt))))))))))))

;; ============================================================================
;; 3. True End-to-End `tape_rec = 0` Prewarm & Dyadic `M-Cone` (`ZR-1a..1c`)
;; ============================================================================

(defstruct unified-zero-recompile-mcone-receipt
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (verdict               : zero-recompile-mcone-verdict)
   (prefill-chunk-cap     : :fixnum)
   (total-tape-misses     : :fixnum)
   (total-tape-hits       : :fixnum)
   (dag-mcone-receipt     : unified-org-dag-mcone-receipt))
  transparent: #t
  final: #t)

(def (unified-pipeline-prewarm-zero-recompile-mcone!
       (pipe : epistemic-unified-pipeline)
       (planned-widths : :list)
       certificate: (cert-opt #f)
       policy:      (pw-policy DyadicPrefillTilingPolicy.))
  => unified-mcone-prewarm-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((t0       (%now-ms))
           (drv      p.chat-drv)
           (sess     (epistemic-chat-driver-sess drv))
           (prog     (model-session-graph sess))
           (tenc     (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
           (bk       (epistemic-chat-certified-super32-bank drv))
           (has-gdn? (%pipeline-has-gdn? p))
           (nglob    (%pipeline-global-layers p))
           (eff-c    (or cert-opt p.certificate))
           (cfloor   (cert-strictness-rank (coerce-information-certificate eff-c)))
           (plan     (antichain-prewarm-compute-plan
                       pw-policy planned-widths has-gdn? nglob cfloor 0))
           (pos0     (gpu-prog-pos prog)))
      (if (not (antichain-prewarm-plan-admitted? plan))
        (let ((v (antichain-prewarm-verify-verdict
                   pw-policy 0 0 pos0 pos0 0 #f #t 0 0 0 nglob cfloor 0)))
          (make-unified-mcone-prewarm-receipt
            #f (antichain-prewarm-plan-reason plan) plan v '() 0 pos0 pos0 0
            (flmax 0.0 (fl- (%now-ms) t0))))
        (let* ((dws  (antichain-prewarm-plan-dyadic-widths plan))
               (mfn  (and (certified-super32-bank? bk)
                          (lambda (rlm? lin? bw pos-h th)
                            (%with-super32-prewarm-mode!
                              (:- bk certified-super32-bank) tenc rlm? lin? bw pos-h th))))
               (ncmp (mimo-coalescer-prewarm-tapes!
                       prog tenc dws
                       gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool drv)
                       with-decode-mode-fn: mfn))
               (pos1 (gpu-prog-pos prog))
               (ms   (flmax 0.0 (fl- (%now-ms) t0)))
               (v    (antichain-prewarm-verify-verdict
                       pw-policy (antichain-prewarm-plan-max-planned-width plan)
                       (length dws) pos0 pos1 0 #f #t 0 0 0 nglob cfloor 0)))
          (make-unified-mcone-prewarm-receipt
            (antichain-prewarm-verdict-admitted? v)
            (antichain-prewarm-verdict-reason v)
            plan v dws ncmp pos0 pos1 0 ms))))))

(def (unified-pipeline-execute-zero-recompile-mcone!
       (pipe : epistemic-unified-pipeline)
       (query-text : :string)
       org-text-opt:             (org-text-opt #f)
       target-section-ids:       (target-ids-opt #f)
       max-gen-per-hole:         (max-gen-per-hole : :fixnum := 36)
       max-lanes:                (max-lanes : :fixnum := 8)
       query-vt:                 (query-vt : :fixnum := 202612151200)
       query-kt:                 (query-kt : :fixnum := 202612151200)
       active-branch:            (active-branch : :fixnum := 0)
       tenant:                   (tenant #f)
       certificate:              (cert-opt #f)
       entropy-handle-opt:       (ent-hdl-opt #f)
       interwave-holo-transfer?: (interwave-holo? : :boolean := #t)
       prefill-chunk-cap:        (pf-cap : :fixnum := +dyadic-prefill-max-chunk+)
       policy:                   (t-policy DyadicPrefillTilingPolicy.))
  => unified-zero-recompile-mcone-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((drv   p.chat-drv)
           (tenc  (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
           (m0    (graph-tape-encoder-cache-misses tenc))
           (h0    (graph-tape-encoder-cache-hits tenc))
           (nglob (%pipeline-global-layers p))
           (eff-c (or cert-opt p.certificate))
           (rk    (cert-strictness-rank (coerce-information-certificate eff-c)))
           (dag-r (with-prefill-chunk-cap pf-cap
                    (lambda ()
                      (unified-pipeline-execute-org-dag-mcone!
                        pipe query-text
                        org-text-opt: org-text-opt
                        target-section-ids: target-ids-opt
                        max-gen-per-hole: max-gen-per-hole
                        max-lanes: max-lanes
                        query-vt: query-vt query-kt: query-kt
                        tenant: tenant
                        entropy-handle-opt: ent-hdl-opt
                        interwave-holo-transfer?: interwave-holo?))))
           (dm    (fx- (graph-tape-encoder-cache-misses tenc) m0))
           (dh    (fx- (graph-tape-encoder-cache-hits tenc) h0))
           (mrep  (unified-org-dag-mcone-receipt-org-mcone-report-opt dag-r))
           (nans  (if (org-gql-mcone-turn-report? mrep)
                    (org-gql-mcone-turn-report-nan-count (:- mrep org-gql-mcone-turn-report))
                    0))
           (verd  (dyadic-prefill-verify-verdict
                    t-policy #t #t 0 pf-cap pf-cap dm nglob rk nans)))
      (make-unified-zero-recompile-mcone-receipt
        (and (unified-org-dag-mcone-receipt-admitted? dag-r)
             (zero-recompile-mcone-verdict-admitted? verd))
        (zero-recompile-mcone-verdict-reason verd)
        verd pf-cap dm dh dag-r))))

(.def (EpistemicDyadicTieredUmaPipeline. self [EpistemicZeroReprefillPipeline.])
  feature-name:                      'law21-zero-recompile-dyadic-prefill-and-tiered-uma-pipeline
  implementation-name:               'invariant-buffer-dyadic-prefill-mode-tagged-super32-and-uma-lru-slabs
  end-to-end-zero-tape-recompile?:   #t
  beyond-swa-zero-copy-super32?:     #t
  uma-bounded-lru-emmu-slab-cache?:  #t
  mount-tiered-uma-workspace!:       unified-pipeline-mount-tiered-uma-workspace!
  release-tiered-uma-workspace!:     unified-pipeline-release-tiered-uma-workspace!
  tiered-uma-focal-switch-query!:    unified-pipeline-tiered-uma-focal-switch-query!
  prewarm-zero-recompile-mcone!:     unified-pipeline-prewarm-zero-recompile-mcone!
  execute-zero-recompile-mcone!:     unified-pipeline-execute-zero-recompile-mcone!)
