;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fifth lazy witness replay shard (Witnesses #89+) loaded on demand by
;;; `t/conformance/algorithmic-witness-replay.ss` (kept modular and < 800 LOC).

(import "./witness-replay-common"
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/draft-federation-arbiter
        :tao3k/kontinuum/compiler/stratum-graph-kv/core)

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
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT5] " prop)
       (exit 0)))))
