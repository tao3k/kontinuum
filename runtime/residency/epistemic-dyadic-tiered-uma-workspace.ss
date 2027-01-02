;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-dyadic-tiered-uma-workspace
;;;
;;; Tiered Beyond-SWA / UMA-Bounded LRU `EMUU-KV` Workspace Mount, Eviction,
;;; Release, and Compile-Only `Super32` Prewarm Mode Helpers.
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-coupling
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
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
        "epistemic-session-warmup.ss"
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-memory-evolution.ss"
        "epistemic-unified-pipeline.ss")

(export
  (struct-out uma-slab-lru-entry)
  (struct-out unified-tiered-uma-workspace)
  unified-pipeline-mount-tiered-uma-workspace!
  unified-pipeline-release-tiered-uma-workspace!
  %now-ms
  %list->s32
  %take-first
  %repeat-token
  %neutral-pad-token-id
  %pipeline-global-layers
  %pipeline-has-gdn?
  %pipeline-has-swa?
  %pipeline-swa-window
  %estimate-emmu-slab-bytes
  %seed-focal-only-drafters!
  %with-super32-prewarm-mode!
  %ws-lru-entries
  %ws-evict-victims!)

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

(def (%repeat-token (tid : :fixnum) (cnt : :fixnum)) => :list
  (let lp ((rem cnt) (acc '()))
    (if (fx<= rem 0)
      acc
      (lp (fx- rem 1) (cons tid acc)))))

(def (%neutral-pad-token-id sess (fallback-tok : :fixnum)) => :fixnum
  (let ((sp (model-session-encode-text sess " ")))
    (if (pair? sp)
      (:- (car sp) :fixnum)
      (let ((nl (model-session-encode-text sess "\n")))
        (if (pair? nl) (:- (car nl) :fixnum) fallback-tok)))))

(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk)
      (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank)))
      0)))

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

;; Compile-only `Super32` mode-switching helper:
;; temporarily exposes exact `Super32` + `Split-K` metadata during `mimo-coalescer-prewarm-tapes!`
;; with ZERO GPU dispatches, ZERO KV pos mutation, and ZERO destructive cache wipes.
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
;; Tiered Beyond-SWA / UMA-Bounded LRU `EMUU-KV` Workspace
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
   ;; UMA-Bounded LRU `EMUU-KV` Slab Cache state (zero leaks)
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
              (set! (unified-tiered-uma-workspace-active-slab-bytes ws)
                (fxmax 0 (fx- (unified-tiered-uma-workspace-active-slab-bytes ws) le.slab-bytes)))
              (set! (unified-tiered-uma-workspace-freed-slab-bytes ws)
                (fx+ (unified-tiered-uma-workspace-freed-slab-bytes ws) le.slab-bytes))
              (set! (unified-tiered-uma-workspace-slab-evictions ws)
                (fx+ (unified-tiered-uma-workspace-slab-evictions ws) 1))))))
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
