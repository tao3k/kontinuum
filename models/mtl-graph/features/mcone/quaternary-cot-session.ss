;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/quaternary-cot-session
;;; Feature:   `(+mcone)` — Live GPU Hybrid-SSM `<think>` Clean Turn-Boundary
;;;            Compaction & Quaternary State Manifold Session Integration.
;;;
;;; Executes on ANY live `Models.MtlGraph` GPU session (both dense hybrid GDN+GQA
;;; such as `OpenJEV-4B` and Over-RAM 35B MoE hybrid GDN+GQA such as `Qwen4-35B-A3B`):
;;;   1. Before `<think>` opens at position `ts`, snapshots clean pre-`<think>` GPU
;;;      GDN+Short-Conv1D+KV state into `gdn-lineage-pool` (`0` extra forward passes).
;;;   2. Turn 1 generates `<think>` and `Body1` normally so `Body1` attends to 100% of `<think>`.
;;;   3. At Turn Boundary, restores clean pre-`<think>` GPU state (`pos = ts`), replays ONLY
;;;      `Body1` (and optional Turn-2 user delta) directly onto GPU -> `0` historical Prompt
;;;      re-prefill, `0` `<think>` KV/GDN taint, `0-ULP` exact parity with clean `Prompt ++ Body1`.

(import :std/sync/concurrent
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool gdn-pool-release-slot!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-wavefront-governor
                 coexistent-wavefront-governor?
                 coexistent-wavefront-retract-clause!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        "../../session-lineage.ss")

(export
  mtl-graph-session-quaternary-manifold
  mtl-graph-session-capture-pre-think!
  mtl-graph-session-compact-cot-turn!
  mtl-graph-session-release-pre-think!)

(declare (block) (standard-bindings) (extended-bindings))

(def +session-quaternary-manifolds+ (make-concurrent-table 16 eq? eq?-hash))

(def (mtl-graph-session-quaternary-manifold sess
       slot-cap:       (slot-cap : :fixnum := 4)
       trust-radius-q: (trust-r : :fixnum := 25))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-quaternary-manifold: invalid session vector" sess))
  (or (concurrent-table-ref +session-quaternary-manifolds+ sess #f)
      (let* ((pool (mtl-graph-session-gdn-pool sess))
             (mf   (qsm.quaternary-gpu-manifold-create
                     (vector-ref sess 2)
                     gdn-pool: pool trust-radius-q: trust-r)))
        (concurrent-table-set! +session-quaternary-manifolds+ sess mf)
        mf)))

;; Capture clean pre-`<think>` GPU `GDN + Short-Conv1D + KV` checkpoint right at
;; the boundary before `<think>` tokens enter recurrent/KV state.
(def (mtl-graph-session-capture-pre-think!
       sess
       epoch:         (ep : :fixnum := 1)
       unified-floor: (ufloor : :fixnum := 0))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-capture-pre-think!: invalid session vector" sess))
  (let ((mf (mtl-graph-session-quaternary-manifold sess)))
    (qsm.quaternary-gpu-capture-pre-think!
      mf (vector-ref sess 7) epoch: ep unified-floor: ufloor)))

;; Replay tokens onto `sess` with exact controllable chunk size (`replay-chunk = 1`
;; matches decode-equivalent `B=1` GEMV reduction order; `replay-chunk = 64` matches
;; chunked prefill).
(def (%replay-tokens-chunked! sess toks (replay-chunk : :fixnum)) => :fixnum
  (if (or (null? toks) (not (vector-ref sess 8)))
    0
    (let* ((g     (vector-ref sess 2))
           (tenc  (vector-ref sess 14))
           (cur   (vector-ref sess 7))
           (seq   (cons cur toks))
           (n     (length seq))
           (n-pf  (fx- n 1))
           (nops  (gpu-prog-op-count g))
           (pos0  (gpu-prog-pos g))
           (chunk (fxmax 1 replay-chunk))
           (s32   (make-s32vector n 0)))
      (let lp ((xs seq) (i 0))
        (when (fx< i n)
          (s32vector-set! s32 i (car xs))
          (lp (cdr xs) (fx+ i 1))))
      (let ((cin  (make-s32vector chunk 0))
            (cout (make-s32vector chunk -1))
            (st4  (make-u32vector 4 0)))
        (for-each
          (lambda (sl)
            (let ((c0 (car sl))
                  (cb (cdr sl)))
              (do ((j 0 (fx+ j 1))) ((fx= j cb))
                (s32vector-set! cin j (s32vector-ref s32 (fx+ c0 j))))
              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                     (tk (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops cb (fx+ pos0 c0) 0 0) -1))
                     (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                     (r2 (if (fx= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                (unless (fx= r2 0)
                  (error "mtl-graph-session-compact-cot-turn!: GPU replay wave failed" r0 tk r1 r2)))))
          (mtl-graph-session-chunk-slices n-pf chunk)))
      (vector-set! sess 7 (s32vector-ref s32 (fx- n 1)))
      (vector-set! sess 8 #t)
      (vector-set! sess 9 #f)
      (:- (length toks) :fixnum))))

;; Turn-Boundary Clean Compaction on live GPU `sess`:
;;   - Restores clean pre-`<think>` GPU `GDN+Conv1D+KV` checkpoint (`pos = ts`, `0` prompt re-prefill!)
;;   - Replays ONLY `body-toks` (plus optional `turn2-delta-toks`) onto GPU (`0` `<think>` taint!)
;; Returns `(values rc reprefill-prompt-toks replayed-body-toks excised-think-toks new-pos)`.
(def (mtl-graph-session-compact-cot-turn!
       sess ckpt (body-toks : :list)
       turn2-delta-toks:    (delta-toks : :list := '())
       unified-floor:       (ufloor : :fixnum := -1)
       replay-chunk:        (replay-chunk : :fixnum := 64)
       coexistent-governor: (co-gov #f)
       think-clause-id:     (think-clause-id : :fixnum := -1))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-compact-cot-turn!: invalid session vector" sess))
  (unless (qsm.cot-pre-think-gpu-checkpoint? ckpt)
    (error "mtl-graph-session-compact-cot-turn!: expected cot-pre-think-gpu-checkpoint" ckpt))
  (let* ((g        (vector-ref sess 2))
         (pre-pos  (gpu-prog-pos g))
         (ts-pos   (qsm.cot-pre-think-gpu-checkpoint-think-start-pos ckpt))
         (blen     (length body-toks))
         (all-toks (if (null? delta-toks) body-toks (append body-toks delta-toks)))
         (excised  (fxmax 0 (fx- (fx- pre-pos ts-pos) blen)))
         (mf       (mtl-graph-session-quaternary-manifold sess)))
    (let-values (((rc rpos _rep rtok)
                  (qsm.quaternary-gpu-restore-pre-think!
                    mf ckpt (length all-toks) unified-floor: ufloor)))
      (if (not (fx= rc 0))
        (values rc 0 0 0 pre-pos)
        (begin
          (when (and (coexistent-wavefront-governor? co-gov) (fx>= think-clause-id 0))
            (coexistent-wavefront-retract-clause! co-gov think-clause-id))
          (vector-set! sess 7 rtok)
          (vector-set! sess 8 #t)
          (vector-set! sess 9 #f)
          (let ((replayed (%replay-tokens-chunked! sess all-toks replay-chunk)))
            (values 0 0 replayed excised (gpu-prog-pos g))))))))

(def (mtl-graph-session-release-pre-think! sess ckpt) => :boolean
  (if (and (mtl-graph-session-vector? sess)
           (qsm.cot-pre-think-gpu-checkpoint? ckpt)
           (qsm.cot-pre-think-gpu-checkpoint-active? ckpt))
    (let* ((pool (mtl-graph-session-gdn-pool sess))
           (ok?  (gdn-pool-release-slot! pool (qsm.cot-pre-think-gpu-checkpoint-slot-id ckpt))))
      (set! (qsm.cot-pre-think-gpu-checkpoint-active? ckpt) #f)
      (and ok? #t))
    #f))
