;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fifth lazy witness replay shard (Witnesses #89+) loaded on demand by
;;; `t/conformance/algorithmic-witness-replay.ss` (kept modular and < 800 LOC).

(import "./witness-replay-common"
        :std/sync/atomic
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-topology-kv-tiered-eviction-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-cross-turn-prefix-reload-policy
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/host-uma-process-lease
        :tao3k/kontinuum/std/algorithms/certificate-morph-and-swap-guard-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/decode/entropy-certificate-bridge
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-fold
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/draft-federation-arbiter
        :tao3k/kontinuum/runtime/decode/features/epistemic-slot-slab/slab
        :tao3k/kontinuum/runtime/decode/features/epistemic-frame-scheduler/scheduler
        :tao3k/kontinuum/runtime/decode/causal-spec
        :tao3k/kontinuum/runtime/decode/graph-dispatch-spec
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/persistent-megakernel-matcher
        :tao3k/kontinuum/runtime/decode/superstage-fusion-rewriter
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine)

;; Witness #89 (`epistemic-async-spill-radix-policy`):
;; Naive ungated async spill enqueues jobs holding live GPU handles and commits
;; DRed-defeated strata. Live `async-spill-admit-enqueue` rejects `gpuHandlesHeld > 0`
;; fail-closed and `async-spill-evaluate-commit-fence` cancels defeated strata.
(def (replay-epistemic-async-spill-naive-gpu-and-fence wit)
  (let* ((gh     (jint (jref wit "gpuHandlesHeld")))
         (sgb    (jint (jref wit "speculativeGpuBytes")))
         (ifb    (jint (jref wit "inflightHostBytes")))
         (jhb    (jint (jref wit "jobHostBytes")))
         (cap    (jint (jref wit "maxCapBytes")))
         (tid    (jref wit "tenantId"))
         (ep     (jint (jref wit "graphEpoch")))
         (def-id (jref wit "defeatedEntity"))
         (dec    (async-spill-admit-enqueue AsyncSpillRadixPolicy. gh sgb ifb jhb cap))
         (fence  (make-async-spill-fence-spec tid ep "cone-main" (list "stratum-ok" def-id) "sha-ok"))
         (verd   (async-spill-evaluate-commit-fence
                   AsyncSpillRadixPolicy. fence tid ep (list def-id) 0)))
    (if (and (not (async-spill-admission-decision-admitted? dec))
             (eq? (async-spill-admission-decision-reason dec) 'reject-gpu-handle-held)
             (not (async-spill-commit-verdict-commit-allowed? verd))
             (eq? (async-spill-commit-verdict-reason verd) 'cancel-dred-defeated)
             (equal? (async-spill-commit-verdict-defeated-hit-id verd) def-id))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-async-spill-radix-policy reason="
                   (async-spill-admission-decision-reason dec)
                   " fence=" (async-spill-commit-verdict-reason verd))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] dec=" dec " verd=" verd)
        (exit 0)))))

;; Witness #90 (`continuation-core`):
;; Naive multi-shot fork clones uncloneable linear handles, rewinds below the
;; unified commit-barrier floor, and admits duplicate quorum issuers. Live
;; `continuation-core` rejects all three fail-closed.
(def (replay-continuation-core-naive-fork-and-barrier wit)
  (let* ((sse-f   (jint (jref wit "sseFlushed")))
         (tool-f  (jint (jref wit "toolCommitFloor")))
         (bad-cut (jint (jref wit "badCutPos")))
         (req-q   (jint (jref wit "requiredQuorum")))
         (dup     (jint (jref wit "dupIssuer")))
         (lin-res (make-continuation-resource 'linear-kv-slab 'h0 #f (lambda (_h) (void))))
         (clone-err?
           (with-catch
             (lambda (e) (continuation-clone-error? e))
             (lambda ()
               (clone-continuation-resources! (list lin-res))
               #f)))
         (cut-ok? (rewind-cut-admitted? bad-cut sse-f tool-f))
         (q-ok?   (calm-quorum-reached? (list dup dup) req-q)))
    (if (and clone-err? (not cut-ok?) (not q-ok?))
      (begin
        (displayln "[WITNESS-REJECTED] continuation-core clone-err=#t cut-ok=#f quorum-ok=#f")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] clone-err=" clone-err?
                   " cut-ok=" cut-ok? " q-ok=" q-ok?)
        (exit 0)))))

;; Witness #91 (`draft-federation-arbiter`):
;; Naive length-only arbitration lets a shallow intra-turn suffix (`depth=2`, `len=8`)
;; shadow a cross-session verified `hi6` anchor (`window=6`, `len=7`), and fails to
;; defend branched suffix trees against `lo4`. Live `draft-federation-arbitrate-depth`
;; enforces context-depth dominance and branched-tree protection.
(def (replay-draft-federation-arbiter-naive-length-only wit)
  (let* ((sx-len    (jint (jref wit "sxLen")))
         (sx-br     (jint (jref wit "sxBranches")))
         (sx-depth  (jint (jref wit "sxMatchDepth")))
         (tj-len    (jint (jref wit "tjLen")))
         (tj-win    (jint (jref wit "tjWindow")))
         (lo-sx-len (jint (jref wit "loBranchedSxLen")))
         (lo-sx-br  (jint (jref wit "loBranchedSxBr")))
         (lo-tj-len (jint (jref wit "loBranchedTjLen")))
         (w-hi6     (draft-federation-arbitrate-depth
                      DraftFederationArbiter. sx-len sx-br sx-depth tj-len 'hi6 tj-win))
         (w-lo4     (draft-federation-arbitrate-depth
                      DraftFederationArbiter. lo-sx-len lo-sx-br 6 lo-tj-len 'lo4 4)))
    (if (and (eq? w-hi6 'trace-jit) (eq? w-lo4 'suffix))
      (begin
        (displayln "[WITNESS-REJECTED] draft-federation-arbiter hi6=" w-hi6 " lo4=" w-lo4)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] hi6=" w-hi6 " lo4=" w-lo4)
        (exit 0)))))

;; Witness #92 (`stratum-graph-kv-core`):
;; Naive single-hop parent lifting severs the C4 Spine on a 2-hop supersession chain
;; `head -> mid2 -> mid1 -> spine`, and naive tail compaction evicts Stratum-0 Spine.
;; Live `c4-epoch-rebase-node-table` transitively lifts `spine` and
;; `c4-compact-tail-node-table` fails closed on Spine drop requests.
(def (replay-stratum-graph-kv-naive-single-hop-rebase wit)
  (let* ((s0  (jref wit "spineId"))
         (m1  (jref wit "midOneId"))
         (m2  (jref wit "midTwoId"))
         (hd  (jref wit "headId"))
         ;; Node tuple: #(id stratum epoch hash suffix? parents deps supersedes)
         (mk  (lambda (id st ep h suf? ps ds sup) (vector id st ep h suf? ps ds sup)))
         (tbl (make-hash-table)))
    (hash-put! tbl s0 (mk s0 0 1 10 #t '() '() #f))
    (hash-put! tbl m1 (mk m1 2 1 20 #f (list s0) '() #f))
    (hash-put! tbl m2 (mk m2 2 2 30 #f (list m1) '() m1))
    (hash-put! tbl hd (mk hd 2 3 40 #f (list m2) '() m2))
    (let-values (((rew did?)
                  (c4-epoch-rebase-node-table
                    tbl (list s0 m1 m2 hd)
                    (lambda (n) (vector-ref n 5))
                    (lambda (n) (vector-ref n 6))
                    (lambda (n) (vector-ref n 7))
                    (lambda (n ps ds sup)
                      (mk (vector-ref n 0) (vector-ref n 1) (vector-ref n 2)
                          (vector-ref n 3) (vector-ref n 4) ps ds sup)))))
      (let* ((pl (c4-linearize-node-table
                   rew hd
                   (lambda (n) (vector-ref n 0))
                   (lambda (n) (vector-ref n 1))
                   (lambda (n) (vector-ref n 2))
                   (lambda (n) (vector-ref n 3))
                   (lambda (n) (vector-ref n 4))
                   (lambda (n) (vector-ref n 5))))
             (spine-err?
               (with-catch
                 (lambda (_e) #t)
                 (lambda ()
                   (c4-compact-tail-node-table
                     rew (list s0 hd) (list s0)
                     (lambda (n) (vector-ref n 1))
                     (lambda (n) (vector-ref n 4)))
                   #f))))
        (if (and did?
                 (not (hash-get rew m1))
                 (not (hash-get rew m2))
                 (equal? pl (list hd s0))
                 spine-err?)
          (begin
            (displayln "[WITNESS-REJECTED] stratum-graph-kv-core mro=" pl " spine-protected=#t")
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] did=" did? " mro=" pl " spine-err=" spine-err?)
            (exit 0)))))))

;; Witness #93 (`epistemic-topology-kv-tiered-eviction`):
;; Naive dense-collapse claims fakeConeBytes < exactFlatBytes on a dense query,
;; and naive LRU evicts uncommitted or foreign-tenant Host-RAM entries.
(def (replay-epistemic-topology-kv-naive-dense-and-evict wit)
  (let* ((tot   (jint (jref wit "totalTokens")))
         (cone  (jint (jref wit "coneTokens")))
         (gh    (jint (jref wit "globalHeads")))
         (hd    (jint (jref wit "headDim")))
         (db    (jint (jref wit "dtypeBytes")))
         (sw    (jint (jref wit "swaWindow")))
         (rec   (jint (jref wit "recurFixedBytes")))
         (mcap  (jint (jref wit "maxHostBytes")))
         (uncb  (jint (jref wit "uncommittedBytes")))
         (forb  (jint (jref wit "foreignTenantBytes")))
         (newb  (jint (jref wit "newEntryBytes")))
         (prof  (topology-kv-build-profile
                  TopologyKvTieredEvictionPolicy.
                  (list (make-topology-attn-layer-descriptor gh hd db 0)
                        (make-topology-attn-layer-descriptor gh hd db sw))
                  rec))
         (exact (topology-kv-exact-bytes TopologyKvTieredEvictionPolicy. prof tot))
         (fake  (quotient exact 2))
         (cert  (topology-kv-certify-accounting
                  TopologyKvTieredEvictionPolicy. prof tot cone exact
                  (topology-kv-profile-global-bpt prof) exact fake))
         (plan  (tiered-host-plan-lru-eviction
                  TopologyKvTieredEvictionPolicy.
                  "tenant-a" "cone-new" newb mcap
                  (list (make-host-radix-eviction-candidate "tenant-a" "cone-unc" uncb 1 #f)
                        (make-host-radix-eviction-candidate "tenant-b" "cone-for" forb 0 #t)))))
    (if (and (not (topology-kv-accounting-certificate-valid? cert))
             (eq? (topology-kv-accounting-certificate-reason cert)
                  'reject-shannon-dense-lower-bound-violation)
             (not (host-radix-eviction-plan-admitted? plan))
             (host-radix-eviction-plan-needs-spill-flush? plan)
             (null? (host-radix-eviction-plan-victim-cone-ids plan))
             (eq? (host-radix-eviction-plan-reason plan)
                  'requires-spill-flush-before-lru-evict))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-topology-kv-tiered-eviction cert="
                   (topology-kv-accounting-certificate-reason cert)
                   " plan=" (host-radix-eviction-plan-reason plan))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] cert=" cert " plan=" plan)
        (exit 0)))))

;; Witness #94 (`superstage-fusion-rewriter`):
;; Naive peephole fusion fuses RMSNORM+MERGE_NORM_SCALE with live b_tmp and
;; fuses ROUTER_TOPK+RMSNORM with dst_m aliased to ids_b.
(def (replay-superstage-fusion-naive-live-and-aliased wit)
  (let* ((H    (jint (jref wit "hiddenDim")))
         (src  (jint (jref wit "srcBuf")))
         (ltmp (jint (jref wit "liveTmpBuf")))
         (yd   (jint (jref wit "ydBuf")))
         (xdst (jint (jref wit "xDstBuf")))
         (cout (jint (jref wit "consumerOutBuf")))
         (idsb (jint (jref wit "routerIdsBuf")))
         (twb  (jint (jref wit "routerTwBuf")))
         (E    (jint (jref wit "numExperts")))
         (K    (jint (jref wit "topK")))
         (mk-op (lambda (pairs)
                  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
                    (for-each (lambda (p) (u32vector-set! v (car p) (cdr p))) pairs)
                    v)))
         (ops (vector
                ;; Op 0: RMSNORM(src -> ltmp)
                (mk-op `((0 . 1) (1 . ,src) (2 . ,ltmp) (9 . 10) (25 . ,H) (33 . #x38D1B717)))
                ;; Op 1: MERGE_NORM_SCALE(yd, ltmp -> xdst)
                (mk-op `((0 . 3) (1 . ,yd) (2 . ,ltmp) (3 . ,xdst) (9 . 11) (10 . 12) (25 . ,H) (33 . #x38D1B717)))
                ;; Op 2: LINEAR reading ltmp (makes ltmp LIVE!)
                (mk-op `((0 . 4) (1 . ,ltmp) (2 . ,cout) (9 . 13) (17 . 2) (25 . ,H) (26 . ,H)))
                ;; Op 3: ROUTER_TOPK(src, ids=idsb, tw=twb)
                (mk-op `((0 . 8) (1 . ,src) (2 . ,idsb) (3 . ,twb) (4 . 9) (9 . 14) (10 . 15) (11 . 16) (12 . 17)
                         (25 . ,H) (26 . ,E) (27 . ,K) (28 . 1) (33 . #x38D1B717)))
                ;; Op 4: RMSNORM(src -> idsb) -- ALIASED to router ids_b!
                (mk-op `((0 . 1) (1 . ,src) (2 . ,idsb) (9 . 18) (25 . ,H) (33 . #x38D1B717)))))
         (tenc (new-graph-tape-encoder
                 (vector-length ops)
                 (lambda (i dst)
                   (let ((s (vector-ref ops i)))
                     (do ((j 0 (fx+ j 1))) ((fx>= j +gpu-op-meta-u32s+))
                       (u32vector-set! dst j (u32vector-ref s j)))))
                 (lambda (_slot _name _a _b _c _d _e) 7)
                 (lambda (_u8 _len) 0)
                 (lambda () #f)))
         (bank (superstage-fusion-bank-discover! tenc)))
    (if (and (fx= (superstage-fusion-bank-plan-rmsnorm-merge bank) 0)
             (fx= (superstage-fusion-bank-plan-router-dual bank) 0))
      (begin
        (displayln "[WITNESS-REJECTED] superstage-fusion-rewriter plan-mrg=0 plan-rdual=0")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] bank=" (superstage-fusion-bank-stats bank))
        (exit 0)))))

;; Witness #95 (`persistent-megakernel-matcher`):
;; Naive unguarded matcher collapses FFN4 despite live y_down consumer and
;; collapses cat2/wide-qkv at H=32 (not 64-aligned).
(def (replay-persistent-megakernel-naive-unaligned-and-live wit)
  (let* ((H32  (jint (jref wit "hiddenUnaligned")))
         (H64  (jint (jref wit "hiddenAligned")))
         (F    (jint (jref wit "ffnDim")))
         (xin  (jint (jref wit "xIn")))
         (xnm  (jint (jref wit "xNorm")))
         (hmid (jint (jref wit "hMid")))
         (ydwn (jint (jref wit "yDown")))
         (cout (jint (jref wit "liveConsumerOut")))
         (mk-op (lambda (pairs)
                  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
                    (for-each (lambda (p) (u32vector-set! v (car p) (cdr p))) pairs)
                    v)))
         ;; 5-op FFN4 where op 4 reads ydwn -> ydwn is LIVE
         (ffn-ops (vector
                    (mk-op `((0 . 1) (1 . ,xin) (2 . ,xnm) (9 . 10) (25 . ,H64) (33 . #x38D1B717)))
                    (mk-op `((0 . 5) (1 . ,xnm) (2 . ,hmid) (9 . 11) (10 . 12) (17 . 2) (18 . 2) (25 . ,F) (26 . ,H64) (27 . 0)))
                    (mk-op `((0 . 4) (1 . ,hmid) (2 . ,ydwn) (9 . 13) (17 . 2) (25 . ,H64) (26 . ,F) (27 . 0) (28 . 1)))
                    (mk-op `((0 . 21) (1 . ,xin) (2 . ,ydwn) (25 . ,H64) (33 . #x3F800000)))
                    (mk-op `((0 . 4) (1 . ,ydwn) (2 . ,cout) (9 . 14) (17 . 2) (25 . ,H64) (26 . ,H64) (27 . 0) (28 . 1)))))
         ;; 4-op QKV at H=32 (not 64-aligned) -> wide-rmsnorm-qkv MUST reject
         (qkv32-ops (vector
                      (mk-op `((0 . 1) (1 . ,xin) (2 . ,xnm) (9 . 10) (25 . ,H32) (33 . #x38D1B717)))
                      (mk-op `((0 . 4) (1 . ,xnm) (2 . 6) (9 . 11) (17 . 2) (25 . ,H32) (26 . ,H32) (27 . 0) (28 . 1)))
                      (mk-op `((0 . 4) (1 . ,xnm) (2 . 7) (9 . 12) (17 . 2) (25 . ,H32) (26 . ,H32) (27 . 0) (28 . 1)))
                      (mk-op `((0 . 4) (1 . ,xnm) (2 . 8) (9 . 13) (17 . 2) (25 . ,H32) (26 . ,H32) (27 . 0) (28 . 1)))))
         (m-ffn (pvm-match-ffn-at (lambda (i) (vector-ref ffn-ops i)) 0 (vector-length ffn-ops)))
         (m-wq  (pvm-match-wide-rmsnorm-qkv-at (lambda (i) (vector-ref qkv32-ops i)) 0 (vector-length qkv32-ops))))
    (if (and (not m-ffn) (not m-wq))
      (begin
        (displayln "[WITNESS-REJECTED] persistent-megakernel-matcher ffn-live-ydown=#f wide-qkv-h32=#f")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] m-ffn=" m-ffn " m-wq=" m-wq)
        (exit 0)))))

;; Witness #96 (`stratum-ascent-engine`):
;; Naive 1-hop Datalog misses transitive invalidation of leafDep and misses
;; 2-hop dead_override of verOld when verMid is absent from view_member.
(def (replay-stratum-ascent-naive-single-hop wit)
  (let* ((root  (jref wit "mutRoot"))
         (mid   (jref wit "midDep"))
         (leaf  (jref wit "leafDep"))
         (v1    (jref wit "verOld"))
         (v2    (jref wit "verMid"))
         (v3    (jref wit "verNew"))
         (clean (jref wit "cleanPic"))
         (sh    (jint (jref wit "spineHash")))
         (pm    (jref wit "peerMatch"))
         (po    (jref wit "peerOther"))
         ;; Node tuple: #(stratum suffix? parents deps supersedes)
         (tbl   (make-hash-table)))
    (hash-put! tbl root  (vector 2 #f '() '() #f))
    (hash-put! tbl mid   (vector 2 #f '() '() root))
    (hash-put! tbl leaf  (vector 3 #f '() (list mid) #f))
    (hash-put! tbl v1    (vector 2 #f '() '() #f))
    (hash-put! tbl v2    (vector 2 #f '() '() v1))
    (hash-put! tbl v3    (vector 2 #f '() '() v2))
    (hash-put! tbl clean (vector 3 #f '() '() #f))
    (c4-ascent-memo-reset!)
    (let ((ans (c4-ascent-analyze-table
                 tbl
                 (list root leaf v1 v3 clean)
                 (list root)
                 sh
                 (list (cons pm sh) (cons po (fx+ sh 111)))
                 (lambda (n) (vector-ref n 0))
                 (lambda (n) (vector-ref n 1))
                 (lambda (n) (vector-ref n 2))
                 (lambda (n) (vector-ref n 3))
                 (lambda (n) (vector-ref n 4)))))
      (if (and (equal? (c4-ascent-analysis-invalidated-nodes ans)
                       (c4-stable-sort (list root mid leaf) string<?))
               (equal? (c4-ascent-analysis-dead-overrides ans) (list v1))
               (equal? (c4-ascent-analysis-pic-eligible-nodes ans) (list clean))
               (equal? (c4-ascent-analysis-shared-spine-peers ans) (list pm)))
        (begin
          (displayln "[WITNESS-REJECTED] stratum-ascent-engine inv="
                     (c4-ascent-analysis-invalidated-nodes ans)
                     " dead=" (c4-ascent-analysis-dead-overrides ans))
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] inv=" (c4-ascent-analysis-invalidated-nodes ans)
                     " dead=" (c4-ascent-analysis-dead-overrides ans)
                     " pic=" (c4-ascent-analysis-pic-eligible-nodes ans)
                     " peers=" (c4-ascent-analysis-shared-spine-peers ans))
          (exit 0))))))

;; Witness #97 (`epistemic-slot-slab`):
;; Naive unmasked reads ignore causal bit-epoch staleness and odd seqlock writers.
;; Live `epistemic-slot-slab-cone-fresh?` rejects cones touching stale causal bits,
;; preserves orthogonal clean cones, and `epistemic-slot-slab-read-seqlock` fails
;; closed after 4 bounded retries on an active odd seqlock.
(def (replay-epistemic-slot-slab-naive-stale-and-seqlock wit)
  (let* ((sb   (jint (jref wit "staleBit")))
         (cb   (jint (jref wit "cleanBit")))
         (sep  (jint (jref wit "stampedEpoch")))
         (wep  (jint (jref wit "slotWorldEpoch")))
         (slot (jint (jref wit "contentionSlot")))
         (ss   (epistemic-slot-slab-create 16))
         (sm   (arithmetic-shift 1 sb))
         (cm   (arithmetic-shift 1 cb)))
    (epistemic-slot-slab-stamp-bit-epochs! ss sm sep)
    (let* ((stale-ok? (epistemic-slot-slab-cone-fresh? ss (bitwise-ior sm cm) wep))
           (clean-ok? (epistemic-slot-slab-cone-fresh? ss cm wep))
           (exact-ok? (epistemic-slot-slab-cone-fresh? ss (bitwise-ior sm cm) sep)))
      (atomic-fxbox-fetch-add! (vector-ref (epistemic-slot-slab-slot-seqs ss) slot) 1 (memory-order release))
      (let-values (((rd-ok? _s _c _p _w) (epistemic-slot-slab-read-seqlock ss slot)))
        (if (and (not stale-ok?) clean-ok? exact-ok? (not rd-ok?)
                 (fx= (epistemic-slot-slab-seqlock-retries ss) 4))
          (begin
            (displayln "[WITNESS-REJECTED] epistemic-slot-slab stale=" stale-ok?
                       " clean=" clean-ok? " oddRead=" rd-ok?
                       " retries=" (epistemic-slot-slab-seqlock-retries ss))
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] stale=" stale-ok? " clean=" clean-ok?
                       " oddRead=" rd-ok? " retries=" (epistemic-slot-slab-seqlock-retries ss))
            (exit 0)))))))

;; Witness #98 (`epistemic-frame-scheduler`):
;; Naive unbounded frame admission violates SLC 24 MiB ceiling, admits background work
;; while foreground is waiting, over-commits 120Hz frame budget, or admits after close.
(def (replay-epistemic-frame-scheduler-naive-overbudget wit)
  (let* ((tlb  (jint (jref wit "slcTlbMib")))
         (lat  (jint (jref wit "slcLatticeMib")))
         (core (jint (jref wit "slcCoreMib")))
         (host (jint (jref wit "hostSlcMib")))
         (bg   (jint (jref wit "bgReqUs")))
         (slc  (jint (jref wit "l3SliceUs")))
         (sched (epistemic-frame-scheduler-create 64))
         (slc-ok? (epistemic-scheduler-slc-admitted? tlb lat core host)))
    (epistemic-scheduler-begin-vsync-frame! sched 1 0)
    (let ((bg-grant (epistemic-scheduler-admit-bg-work! sched bg))
          (req (make-epistemic-request-desc 404 1 1 1 2 3 4 5 4 32 #t #t slc 4096 0.0)))
      (epistemic-scheduler-admit-request! sched req)
      (epistemic-scheduler-admit-request! sched req)
      (epistemic-scheduler-admit-request! sched req)
      (let* ((v-def (epistemic-scheduler-admit-request! sched req))
             (_closed (epistemic-scheduler-close! sched))
             (v-cl  (epistemic-scheduler-admit-request! sched req)))
        (if (and (not slc-ok?)
                 (fx= bg-grant 0)
                 (eq? (epistemic-dispatch-verdict-route v-def) 'l3-deferred-vsync)
                 (fx= (epistemic-dispatch-verdict-granted-us v-def) 0)
                 (fx>= (epistemic-dispatch-verdict-ui-headroom-us v-def) 4333)
                 (eq? (epistemic-dispatch-verdict-route v-cl) 'scheduler-closed))
          (begin
            (displayln "[WITNESS-REJECTED] epistemic-frame-scheduler slcOk=" slc-ok?
                       " bg=" bg-grant " defRoute=" (epistemic-dispatch-verdict-route v-def)
                       " headroom=" (epistemic-dispatch-verdict-ui-headroom-us v-def))
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] slcOk=" slc-ok? " bg=" bg-grant
                       " defRoute=" (epistemic-dispatch-verdict-route v-def))
            (exit 0)))))))

;; Witness #99 (`causal-spec-tree`):
;; Naive unguarded speculative tree accepts cycles, leaks descendants of retracted nodes,
;; and fails Theorem 16 disjointness or high-word 512-bit expert mask packing.
(def (replay-causal-spec-tree-naive-cycle-and-retract wit)
  (let* ((rseed (jint (jref wit "retractSeed")))
         (hexp  (jint (jref wit "highExpert")))
         (mexp  (jint (jref wit "maxExpert")))
         (cyc   (ascent-certify-spec-tree (s32vector -1 2 1) 3))
         (dag   (ascent-certify-spec-tree (s32vector -1 0 1 0) 4 (list rseed)))
         (ret   (causal-spec-tree-cert-retracted-nodes dag))
         (masks (causal-spec-tree-cert-ancestor-masks dag)))
    (register-causal-expert-analyzer! #f)
    (let* ((plan (ascent-govern-decode-experts
                   (list 0 1 2 3 4 hexp mexp)
                   '(0) '(1) (list (cons 2 hexp) (cons 3 4))
                   '(2 3) '(3) (list hexp) 4))
           (prot (append (causal-expert-budget-plan-must-pin plan)
                         (causal-expert-budget-plan-causal-active plan)))
           (ev   (causal-expert-budget-plan-safe-evict plan))
           (disjoint? (let lp ((xs ev))
                        (or (null? xs) (and (not (member (car xs) prot)) (lp (cdr xs))))))
           (m8   (pack-experts->u64-mask8 (list -1 hexp mexp 512))))
      (if (and (not (causal-spec-tree-cert-ok? cyc))
               (causal-spec-tree-cert-ok? dag)
               (member 1 ret) (member 2 ret) (not (member 3 ret))
               (= (u64vector-ref masks 2) 7)
               (= (u64vector-ref masks 3) 9)
               disjoint?
               (= (u64vector-ref m8 (fxarithmetic-shift-right hexp 6))
                  (arithmetic-shift 1 (fxand hexp 63)))
               (= (u64vector-ref m8 7) (arithmetic-shift 1 63)))
        (begin
          (displayln "[WITNESS-REJECTED] causal-spec-tree cycOk=" (causal-spec-tree-cert-ok? cyc)
                     " ret=" ret " disjoint=" disjoint?)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] cycOk=" (causal-spec-tree-cert-ok? cyc)
                     " ret=" ret " disjoint=" disjoint?)
          (exit 0))))))

;; Witness #100 (`graph-dispatch-spec`):
;; Naive head-role split drops retrieval heads under strict 0-ULP audit and allows
;; negative post-softcap mu2 or out-of-range batch/head-dim admission.
(def (replay-graph-dispatch-spec-naive-audit-drop wit)
  (let* ((nq   (jint (jref wit "nQ")))
         (nkv  (jint (jref wit "nKv")))
         (hd   (jint (jref wit "headDim")))
         (blks (jint (jref wit "maxBlks")))
         (b    (jint (jref wit "batch")))
         (nmu  (jref wit "negMu"))
         (pmu  (jref wit "posMu")))
    (set-prefill-audit-exact! #t)
    (let* ((clamped (set-prefill-post-softcap-mu2! nmu))
           (p-aud   (epistemic-attn-dispatch-plan nq nkv hd 0 blks b))
           (_mu2    (set-prefill-post-softcap-mu2! pmu))
           (p-shift (epistemic-attn-dispatch-plan nq nkv hd 0 blks b))
           (p-small (epistemic-attn-dispatch-plan nq nkv hd 0 blks 32))
           (p-badhd (epistemic-attn-dispatch-plan nq nkv 64 0 blks b)))
      (set-prefill-post-softcap-mu2! 0.0)
      (set-prefill-audit-exact! #f)
      (if (and (fl= clamped 0.0)
               (pair? p-aud)
               (= (list-ref p-aud 4) #xFFFFFFFF)
               (= (list-ref p-aud 6) 11)
               (= (list-ref p-aud 7) #x41902CB0)
               (pair? p-shift)
               (> (list-ref p-shift 7) #x41902CB0)
               (not p-small)
               (not p-badhd))
        (begin
          (displayln "[WITNESS-REJECTED] graph-dispatch-spec flgs=" (list-ref p-aud 6)
                     " theta=" (list-ref p-aud 7) " shifted=" (list-ref p-shift 7))
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] clamped=" clamped " p-aud=" p-aud)
          (exit 0))))))

;; Witness #101 (`cross-turn-prefix-reload-policy`):
;; Naive intra-batch short-prefix lookup and unprotected LRU eviction miss the
;; resident longest cross-turn prefix, allow GPU handles during cold reload, and
;; evict protected multi-turn parents ahead of probationary leaves.
(def (replay-cross-turn-prefix-reload-naive-short-and-evict wit)
  (let* ((ten    (jref wit "tenant"))
         (ften   (jref wit "foreignTenant"))
         (lbytes (jint (jref wit "longBytes")))
         (sbytes (jint (jref wit "shortBytes")))
         (pbytes (jint (jref wit "parentBytes")))
         (vbytes (jint (jref wit "leafBytes")))
         (abytes (jint (jref wit "admitBytes")))
         (mcap   (jint (jref wit "maxCap")))
         (p-long (make-cross-turn-prefix-probe ten "c12" '("s1" "s2") 2 #t #f #t #t #t #t lbytes))
         (p-shrt (make-cross-turn-prefix-probe ten "c1"  '("s1")      1 #t #f #t #t #t #t sbytes))
         (p-for  (make-cross-turn-prefix-probe ften "c123" '("s1" "s2" "s3") 3 #t #f #t #t #t #t lbytes))
         (res    (cross-turn-select-longest-prefix CrossTurnPrefixReloadPolicy. ten (list p-for p-shrt p-long)))
         (fence  (make-async-cold-reload-fence-spec ten "c12" '("s1" "s2") 1 "sha-ok" 4096))
         (v-gpu  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. fence ten 1 '() "sha-ok" 1 0))
         (parent (make-scan-resistant-eviction-candidate ten "parent" pbytes 1 2 #t #t))
         (leaf   (make-scan-resistant-eviction-candidate ten "leaf"   vbytes 5 1 #f #t))
         (plan   (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. ten "new" abytes mcap (list parent leaf))))
    (if (and (cross-turn-prefix-resolution-found? res)
             (= (cross-turn-prefix-resolution-prefix-len res) 2)
             (= (cross-turn-prefix-resolution-fg-disk-bytes res) 0)
             (not (async-cold-reload-verdict-commit-allowed? v-gpu))
             (scan-resistant-eviction-plan-admitted? plan)
             (= (scan-resistant-eviction-plan-probationary-evicted plan) 1)
             (= (scan-resistant-eviction-plan-protected-evicted plan) 0))
      (begin
        (displayln "[WITNESS-REJECTED] cross-turn-prefix-reload-policy len="
                   (cross-turn-prefix-resolution-prefix-len res)
                   " victims=" (scan-resistant-eviction-plan-victim-cone-ids plan))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] res=" res " plan=" plan)
        (exit 0)))))

;; Witness #102 (`host-uma-process-lease`):
;; Naive admission ignores lazy-mmap peer reservations, dual-primary exclusion,
;; static UMA ceiling, and warn-pressure background reload blocking.
(def (replay-host-uma-process-lease-naive-lazy-and-dual wit)
  (let* ((tot   (jint (jref wit "totalRamMb")))
         (avail (jint (jref wit "effectiveAvailMb")))
         (gcap  (jint (jref wit "gpuWorkingSetCapMb")))
         (req   (jint (jref wit "primaryReqMb")))
         (over  (jint (jref wit "staticOverCapMb")))
         (tel   (make-host-memory-telemetry
                  tot avail avail 4096 0 0 0 0 0 0 50 gcap 0 0 0 0 12 8 4 #t))
         (twarn (make-host-memory-telemetry
                  tot 20000 20000 4096 0 0 0 0 0 1 50 gcap 0 0 0 0 12 8 4 #t))
         (peer  (make-host-uma-process-reservation "uma-a" 81964 'primary req 0 req "gemma4" 1))
         (res   (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. tot #t))
         (cap   (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel))
         (v2    (host-uma-classify-admission HostUmaCrossProcessGuard. tel (list peer) 'primary req #t 0.0))
         (vst   (host-uma-classify-admission HostUmaCrossProcessGuard. tel '() 'primary over #t 300.0))
         (bg?   (host-uma-bg-reload-pressure-safe? telemetry: twarn)))
    (if (and (= res 11468)
             (= cap 21300)
             (eq? (host-uma-admission-verdict-action v2) 'reject-timeout)
             (eq? (host-uma-admission-verdict-action vst) 'reject-static)
             (not bg?))
      (begin
        (displayln "[WITNESS-REJECTED] host-uma-process-lease res=" res " cap=" cap
                   " v2=" (host-uma-admission-verdict-action v2))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] res=" res " cap=" cap " v2=" v2)
        (exit 0)))))

;; Witness #103 (`entropy-certificate-bridge`):
;; Naive entropy bridge weakens a caller-pinned ZeroUlpExact floor or relaxes
;; prematurely on a single calm wave instead of respecting dwell and snap-back.
(def (replay-entropy-certificate-bridge-naive-floor-and-relax wit)
  (let* ((calm   (jint (jref wit "calmEntropyMbits")))
         (spike  (jint (jref wit "spikeEntropyMbits")))
         (wmar   (jint (jref wit "wideMarginMilli")))
         (nmar   (jint (jref wit "narrowMarginMilli")))
         (b-pin  (create-entropy-certificate-bridge caller-floor: ZeroUlpExactCert.))
         (b-rel  (create-entropy-certificate-bridge caller-floor: BoundedKlCert.)))
    (do ((i 0 (fx+ i 1))) ((fx>= i 4))
      (entropy-certificate-bridge-observe-wave! b-pin #t calm wmar))
    (let-values (((r1 _m1) (entropy-certificate-bridge-observe-wave! b-rel #t calm wmar)))
      (let-values (((r2 _m2) (entropy-certificate-bridge-observe-wave! b-rel #t calm wmar)))
        (let-values (((r3 _m3) (entropy-certificate-bridge-observe-wave! b-rel #t calm wmar)))
          (let-values (((rs _ms) (entropy-certificate-bridge-observe-wave! b-rel #t calm nmar)))
            (let-values (((rp _mp) (entropy-certificate-bridge-observe-wave! b-pin #t spike wmar)))
              (if (and (= (cdr (assq 'eff-rank (entropy-certificate-bridge-stats b-pin))) +cert-rank-zero-ulp+)
                       (= r1 +cert-rank-zero-ulp+)
                       (= r2 +cert-rank-zero-ulp+)
                       (= r3 +cert-rank-argmax+)
                       (= rs +cert-rank-zero-ulp+)
                       (= rp +cert-rank-zero-ulp+))
                (begin
                  (displayln "[WITNESS-REJECTED] entropy-certificate-bridge r1=" r1
                             " r3=" r3 " snap=" rs)
                  (exit 1))
                (begin
                  (displayln "[WITNESS-UNREJECTED] r1=" r1 " r2=" r2 " r3=" r3 " rs=" rs)
                  (exit 0))))))))))

;; Witness #104 (`thought-graph-fold`):
;; Naive semicolon clause splitting and unrouted reserved keywords corrupt
;; UTF-8 clause counts and diverge from exact CST hole extraction.
(def (replay-thought-graph-fold-naive-keyword-and-split wit)
  (let* ((doc (jref wit "doc"))
         (cls (scan-thought-clause-regions-fast doc)))
    (let-values (((cst-holes cst-gid cst-gdeps _root) (parse-thought-graph->holes doc))
                 ((fld-holes fld-gid fld-gdeps _bndl) (fold-thought-source->holes doc)))
      (if (and (= (length cls) 4)
               (= (length fld-holes) 3)
               (eq? fld-gid 'g0)
               (equal? cst-holes fld-holes)
               (eq? cst-gid fld-gid)
               (equal? cst-gdeps fld-gdeps))
        (begin
          (displayln "[WITNESS-REJECTED] thought-graph-fold clauses=" (length cls)
                     " holes=" (length fld-holes) " goal=" fld-gid)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] clauses=" (length cls) " holes=" (length fld-holes))
          (exit 0))))))

(register-witness-shard-dispatch!
  (lambda (prop wit exp act)
    (cond
      ((string=? prop "naive-ungated-async-spill-admits-gpu-handle-and-defeated-commit")
       (replay-epistemic-async-spill-naive-gpu-and-fence wit))
      ((string=? prop "naive-multishot-fork-skips-linear-clone-and-opaque-barrier")
       (replay-continuation-core-naive-fork-and-barrier wit))
      ((string=? prop "naive-length-only-arbiter-dominates-context-depth-federation")
       (replay-draft-federation-arbiter-naive-length-only wit))
      ((string=? prop "naive-single-hop-rebase-preserves-c4-spine-under-chained-supersession")
       (replay-stratum-graph-kv-naive-single-hop-rebase wit))
      ((string=? prop "naive-dense-collapse-and-uncommitted-lru-eviction-match-law-twenty-eight")
       (replay-epistemic-topology-kv-naive-dense-and-evict wit))
      ((string=? prop "naive-superstage-fusion-ignores-live-scratch-and-buffer-aliasing")
       (replay-superstage-fusion-naive-live-and-aliased wit))
      ((string=? prop "naive-megakernel-matcher-dominates-guarded-liveness-and-alignment-bounds")
       (replay-persistent-megakernel-naive-unaligned-and-live wit))
      ((string=? prop "naive-single-hop-datalog-matches-transitive-ascent-fixpoint-convergence")
       (replay-stratum-ascent-naive-single-hop wit))
      ((string=? prop "naive-unmasked-cone-and-odd-seqlock-preserve-still-slab-freshness-law")
       (replay-epistemic-slot-slab-naive-stale-and-seqlock wit))
      ((string=? prop "naive-unbounded-frame-admit-dominates-vsync-headroom-and-slc-quota")
       (replay-epistemic-frame-scheduler-naive-overbudget wit))
      ((string=? prop "naive-unguarded-spec-tree-and-retract-evict-match-ascent-causal-cert")
       (replay-causal-spec-tree-naive-cycle-and-retract wit))
      ((string=? prop "naive-head-split-under-audit-and-negative-mu2-match-dispatch-spec")
       (replay-graph-dispatch-spec-naive-audit-drop wit))
      ((string=? prop "naive-short-prefix-and-protected-evict-match-law-twenty-nine")
       (replay-cross-turn-prefix-reload-naive-short-and-evict wit))
      ((string=? prop "naive-lazy-mmap-and-dual-primary-respect-windowserver-uma-bound")
       (replay-host-uma-process-lease-naive-lazy-and-dual wit))
      ((string=? prop "naive-floor-weaken-and-single-wave-relax-preserve-entropy-cert-law")
       (replay-entropy-certificate-bridge-naive-floor-and-relax wit))
      ((string=? prop "naive-cst-keyword-drift-and-unquoted-split-match-zero-cst-fold")
       (replay-thought-graph-fold-naive-keyword-and-split wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT5] " prop)
       (exit 0)))))
