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
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-entropy-gov
                 pb-session-discard-pending-r1!
                 pb-session-flush!)
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-chat-org-gql-mcone.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-scale-free-unified-closure.ss"
        "epistemic-compact-focal-closure.ss"
        "epistemic-zero-reprefill-closure.ss"
        "epistemic-dyadic-tiered-uma-workspace.ss")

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
