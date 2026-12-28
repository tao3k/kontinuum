;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-engine/ssm-cot-clean-checkpoint
;;; Module:    Runtime.InferenceEngine
;;;
;;; Hybrid-SSM Pre-`<think>` Clean-State Checkpointing & Turn-Boundary
;;; Body-Compaction Replay (`SSM-CoT-1`):
;;;   On hybrid linear-attention / Gated-DeltaNet SSM models (`Qwen3.5`,
;;;   `model-ssm-decoupled == 1`), Turn-1 `<think>` tokens fold irreversibly
;;;   into the `O(1)` recurrent SSM slot. Attention-KV masking alone cannot
;;;   un-fold `<think>` from the recurrent state.
;;;   1. At Turn-1 `think-start` (exact prefix length `ts`), `ssm-cot-capture-pre-think-snapshot`
;;;      captures a single `O(1)` host `u8vector` copy of the clean pre-`<think>` SSM pool slot
;;;      (`0` extra forward passes, `0` extra KV slabs).
;;;   2. Turn 1 runs `<think>` and `Body1` normally so Turn-1 `Body1` sees 100% of `<think>`.
;;;   3. At Turn-Boundary Pin, `ssm-cot-build-clean-turn-boundary-seq!` COW-forks
;;;      `Prompt [0 .. ts)`, restores the clean pre-`<think>` SSM snapshot into a fresh
;;;      writable SSM slot, and replays ONLY `Body1` at compacted positions `[ts .. ts + |Body1|)`.
;;;   Result: `0-ULP` bit-identical to a fresh clean `Prompt ++ Body1` forward pass,
;;;   `0` `<think>` SSM taint, `0` `<think>` KV footprint, and `0` Prompt re-prefill on Turn 2+!

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export
  ssm-cot-pre-think-snapshot
  ssm-cot-pre-think-snapshot?
  ssm-cot-pre-think-snapshot-think-start
  ssm-cot-pre-think-snapshot-ssm-u8
  ssm-cot-capture-pre-think-snapshot
  ssm-cot-restore-snapshot!
  ssm-cot-build-clean-turn-boundary-seq!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ssm-cot-pre-think-snapshot
  ((think-start : :fixnum)
   (ssm-u8      : :u8vector))
  final: #t)

;; Captures an `O(1)` host `u8vector` snapshot of `seq`'s decoupled SSM pool slot
;; right before `<think>` opens at `think-start`. Returns `#f` for non-SSM models
;; or if the SSM pool / slot is unavailable (fail-closed).
(def (ssm-cot-capture-pre-think-snapshot model seq (think-start : :fixnum))
  (if (or (not (model-instance? model))
          (not (emmu-seq? seq))
          (emmu-seq-released? seq)
          (fx= (model-ssm-decoupled model) 0)
          (fx< think-start 0))
    #f
    (let* ((arena (emmu-seq-arena seq))
           (pool  (and (emmu-slab-arena? arena) (emmu-slab-arena-ssm-pool arena)))
           (sid   (emmu-seq-ssm-slot-id seq)))
      (if (not (emmu-slab-arena? pool))
        #f
        (let ((sbpb (emmu-slab-arena-bytes-per-block pool)))
          (if (fx<= sbpb 0)
            #f
            (let ((buf (make-u8vector sbpb 0)))
              (if (fx>= sid 0)
                (let ((rc (emmu-slab-read-bytes! pool sid buf 0 sbpb)))
                  (if (fx< rc 0)
                    #f
                    (make-ssm-cot-pre-think-snapshot think-start buf)))
                ;; `think-start == 0` with unallocated SSM slot starts cleanly from zeros.
                (if (fx= think-start 0)
                  (make-ssm-cot-pre-think-snapshot 0 buf)
                  #f)))))))))

;; Restores a captured `ssm-cot-pre-think-snapshot` into `target-seq`'s fresh
;; COW-writable decoupled SSM pool slot. Returns `#t` on success, `#f` on failure.
(def (ssm-cot-restore-snapshot! model target-seq (snap : ssm-cot-pre-think-snapshot)) => :boolean
  (if (or (not (model-instance? model))
          (not (emmu-seq? target-seq))
          (emmu-seq-released? target-seq)
          (fx= (model-ssm-decoupled model) 0))
    #f
    (let* ((arena (emmu-seq-arena target-seq))
           (pool  (and (emmu-slab-arena? arena) (emmu-slab-arena-ssm-pool arena)))
           (u8    (ssm-cot-pre-think-snapshot-ssm-u8 snap)))
      (if (not (emmu-slab-arena? pool))
        #f
        (let ((sbpb (emmu-slab-arena-bytes-per-block pool)))
          (if (not (fx= (u8vector-length u8) sbpb))
            #f
            (let ((sid (emmu-seq-ensure-writable-ssm-slot! target-seq)))
              (if (fx< sid 0)
                #f
                (fx>= (emmu-slab-write-bytes! pool sid u8 0 sbpb) 0)))))))))

;; Builds a `0-ULP` clean compacted Turn-Boundary `pinned-session` sequence for
;; hybrid decoupled-SSM models (`Prompt [0 .. ts) ++ Body1`):
;;   - COW-forks `src-seq` up to `ts` (`0` Prompt KV recomputation!),
;;   - restores `snap` into a fresh COW writable SSM slot (`0` `<think>` SSM taint!),
;;   - replays ONLY `body-toks` (list of fixnum token IDs) at compacted positions
;;     `[ts .. ts + |Body1|)` via `forward-row-step!`.
;;
;; Returns `(values clean-seq clean-pvec replayed-body-toks)` on success,
;; or `(values #f #f 0)` fail-closed (releasing any partial fork with `0` leaks).
(def (ssm-cot-build-clean-turn-boundary-seq! model
                                             src-seq
                                             (prompt-pvec : :vector)
                                             (body-toks : :list)
                                             (snap : ssm-cot-pre-think-snapshot))
  (let* ((ts   (ssm-cot-pre-think-snapshot-think-start snap))
         (plen (vector-length prompt-pvec))
         (blen (length body-toks)))
    (if (or (not (model-instance? model))
            (not (emmu-seq? src-seq))
            (emmu-seq-released? src-seq)
            (fx= (model-ssm-decoupled model) 0)
            (fx< ts 0)
            (fx> ts plen))
      (values #f #f 0)
      (let* ((arena (emmu-seq-arena src-seq))
             (tpb   (fxmax 1 (model-tokens-per-block model)))
             (keep-blks (if (fx> ts 0) (fxquotient (fx+ ts tpb -1) tpb) 0))
             (clean-seq (if (fx> keep-blks 0)
                          (emmu-seq-fork-prefix src-seq keep-blks)
                          (emmu-seq-create arena (emmu-seq-max-blocks src-seq)))))
        (if (not clean-seq)
          (values #f #f 0)
          (begin
            ;; Ensure partial tail block is COW-isolated before Body1 overwrites `[ts%tpb .. tpb)`.
            (when (and (fx> keep-blks 0) (fx> (fxmodulo ts tpb) 0))
              (emmu-seq-ensure-writable-block! clean-seq (fx- keep-blks 1)))
            (if (not (ssm-cot-restore-snapshot! model clean-seq snap))
              (begin
                (emmu-seq-release-all! clean-seq)
                (values #f #f 0))
              (let* ((nl (model-n-layers model))
                     (out-len (fx+ ts blen))
                     (clean-pvec (make-vector out-len 0)))
                (let cp-p ((i 0))
                  (when (fx< i ts)
                    (vector-set! clean-pvec i (vector-ref prompt-pvec i))
                    (cp-p (fx+ i 1))))
                (let rp ((xs body-toks) (pos ts))
                  (when (pair? xs)
                    (let ((tok (:- (car xs) :fixnum)))
                      (vector-set! clean-pvec pos tok)
                      (forward-row-step! model clean-seq pos tok #f #f 0 nl #f)
                      (rp (cdr xs) (fx+ pos 1)))))
                (values clean-seq clean-pvec blen)))))))))
