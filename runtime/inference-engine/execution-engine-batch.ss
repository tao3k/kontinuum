;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Batch & Decode Execution Contexts (`runtime/inference-engine/execution-engine-batch.ss`,
;;; split from `execution-engine.ss` under Ceiling XXXVII / M36e modularity closure).
;;;
;;; Strictly `< 200L`, zero C/FFI imports, `final: #t` typed records.

(import :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export (struct-out batch-row)
        (struct-out batch-context)
        (struct-out decode-context)
        batch-ctx-create
        batch-ctx-destroy!
        batch-ctx-tpb
        batch-reset!
        batch-push!
        batch-push-unmasked!
        batch-push-ex!
        batch-push-unmasked-ex!
        batch-exec-rows-core!
        batch-exec!
        batch-result-token
        batch-spec-op-dispatches
        batch-looped-prelude-skips
        batch-set-layer-slice-plan!
        batch-ensure-spec-ssm-ring!
        batch-advise-spec-ssm-ring-idle!
        batch-set-spec-ssm-capture!
        hybrid-ssm-commit-spec-row!
        hybrid-ssm-commit-ring-slot!
        decode-ctx-create
        decode-ctx-destroy!
        model-decode-step!)

;; ── Typed Batch & Decode Records ─────────────────────────────────────────────

(defstruct batch-row
  (seq pos tok mask want-logits)
  transparent: #t
  final: #t)

(defstruct batch-context
  (model max-batch max-seq tpb rows count results logits-rows logits-fnv64
   hidden-rows
   spec-op-dispatches looped-prelude-skips
   slice-start slice-end slice-flags
   ssm-ring ssm-ring-cap ssm-capture?)
  transparent: #t
  final: #t)

(defstruct decode-context
  (model max-seq-len)
  transparent: #t
  final: #t)

;; ── Batch & Decode Context Lifecycle ─────────────────────────────────────────

(def (batch-ctx-create model max-batch max-seq)
  (if (or (not (model-instance? model)) (<= max-batch 0) (<= max-seq 0))
    #f
    (let ((hrows (make-vector max-batch #f))
          (hdim  (max 1 (model-hidden-dim model))))
      (let lp ((i 0))
        (when (fx< i max-batch)
          (vector-set! hrows i (make-f32vector hdim 0.0))
          (lp (fx+ i 1))))
      (make-batch-context
        model max-batch max-seq (max 1 (model-tokens-per-block model))
        (make-vector max-batch #f) 0
        (make-s32vector max-batch 0)
        (make-vector max-batch #f)
        (make-u64vector max-batch 0)
        hrows
        0 0 0 (model-n-layers model) 0
        #f 0 #f))))

(def (batch-ctx-destroy! _bc) (void))

(def (batch-ctx-tpb bc)
  (if (batch-context? bc) (batch-context-tpb bc) 16))

(def (batch-reset! bc)
  (when (batch-context? bc)
    (set! (batch-context-count bc) 0)
    (let ((m (batch-context-model bc)))
      (set! (batch-context-slice-start bc) 0)
      (set! (batch-context-slice-end bc) (model-n-layers m))
      (set! (batch-context-slice-flags bc) 0)))
  (void))

(def (%push-row! bc seq pos tok mask want-logits)
  (if (or (not (batch-context? bc))
          (fx>= (batch-context-count bc) (batch-context-max-batch bc)))
    -1
    (let ((idx (batch-context-count bc)))
      (vector-set! (batch-context-rows bc) idx (make-batch-row seq pos tok mask want-logits))
      (set! (batch-context-count bc) (fx+ idx 1))
      idx)))

(def (batch-push! bc seq pos tok mask) (%push-row! bc seq pos tok mask 1))
(def (batch-push-unmasked! bc seq pos tok) (%push-row! bc seq pos tok #f 1))
(def (batch-push-ex! bc seq pos tok mask wl) (%push-row! bc seq pos tok mask wl))
(def (batch-push-unmasked-ex! bc seq pos tok wl) (%push-row! bc seq pos tok #f wl))

(def (batch-result-token bc idx)
  (if (and (batch-context? bc) (fx>= idx 0) (fx< idx (batch-context-max-batch bc)))
    (s32vector-ref (batch-context-results bc) idx)
    -1))

(def (batch-spec-op-dispatches bc)
  (if (batch-context? bc) (batch-context-spec-op-dispatches bc) 0))

(def (batch-looped-prelude-skips bc)
  (if (batch-context? bc) (batch-context-looped-prelude-skips bc) 0))

(def (batch-set-layer-slice-plan! bc start-l end-l flags)
  (when (batch-context? bc)
    (let ((nl (model-n-layers (batch-context-model bc))))
      (set! (batch-context-slice-start bc) (max 0 (min nl start-l)))
      (set! (batch-context-slice-end bc)   (max 0 (min nl (if (fx= end-l 0) nl end-l))))
      (set! (batch-context-slice-flags bc) flags)))
  (void))

(def (batch-ensure-spec-ssm-ring! bc model rows)
  (if (or (not (batch-context? bc)) (<= rows 0))
    0
    (begin
      (when (or (not (batch-context-ssm-ring bc))
                (< (batch-context-ssm-ring-cap bc) rows))
        (set! (batch-context-ssm-ring bc) (make-vector rows #f))
        (set! (batch-context-ssm-ring-cap bc) rows))
      1)))

(def (batch-advise-spec-ssm-ring-idle! bc model keep-rows)
  (if (not (batch-context? bc))
    0
    (let* ((cap (batch-context-ssm-ring-cap bc))
           (drop (max 0 (- cap keep-rows)))
           (sb (max 64 (model-ssm-snapshot-bytes model))))
      (when (and (> drop 0) (batch-context-ssm-ring bc))
        (let ((r (batch-context-ssm-ring bc)))
          (let lp ((i keep-rows))
            (when (fx< i cap) (vector-set! r i #f) (lp (fx+ i 1))))))
      (* drop sb))))

(def (batch-set-spec-ssm-capture! bc enable)
  (when (batch-context? bc)
    (set! (batch-context-ssm-capture? bc) (not (fx= enable 0))))
  (void))

(def (hybrid-ssm-commit-spec-row! model seq blk-idx bc row-idx)
  (if (and (batch-context? bc) (batch-context-ssm-ring bc)
           (fx>= row-idx 0) (fx< row-idx (batch-context-ssm-ring-cap bc)))
    (commit-ssm-state-to-seq! model seq blk-idx (vector-ref (batch-context-ssm-ring bc) row-idx))
    1))

(def (hybrid-ssm-commit-ring-slot! model seq win-blk bc ring-slot _fast _pos)
  (hybrid-ssm-commit-spec-row! model seq win-blk bc ring-slot))

(def (decode-ctx-create model max-seq-len)
  (and (model-instance? model) (make-decode-context model max-seq-len)))

(def (decode-ctx-destroy! _ctx) (void))

(def (model-decode-step! model _dctx seq pos tok allowed-mask-lo)
  (if (not (model-instance? model))
    -1
    (let-values (((nt _logits _fnv)
                  (forward-row-step! model seq pos tok allowed-mask-lo #f 0 (model-n-layers model) #f)))
      nt)))

;; ── Core Row-Stepping Forward Driver (Shared by Direct & Engine Execution) ───

(def (batch-exec-rows-core! model bc compute-logits on-row-logits)
  (let* ((n     (batch-context-count bc))
         (rows  (batch-context-rows bc))
         (res   (batch-context-results bc))
         (lrows (batch-context-logits-rows bc))
         (lfnv  (batch-context-logits-fnv64 bc))
         (sl-s  (batch-context-slice-start bc))
         (sl-e  (batch-context-slice-end bc))
         (cap?  (and (batch-context-ssm-capture? bc) (batch-context-ssm-ring bc)))
         (nl    (model-logical-cache-slots model)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((r    (vector-ref rows i))
               (cvec (and cap? (< i (batch-context-ssm-ring-cap bc))
                          (let ((v (make-vector (max 1 nl) #f)))
                            (vector-set! (batch-context-ssm-ring bc) i v)
                            v)))
               (wl?  (or (not (fx= compute-logits 0)) (not (fx= (batch-row-want-logits r) 0))))
               (hbuf (vector-ref (batch-context-hidden-rows bc) i)))
          (let-values (((nt logits fnv)
                        (forward-row-step! model (batch-row-seq r) (batch-row-pos r)
                                           (batch-row-tok r) (batch-row-mask r)
                                           wl? sl-s sl-e cvec hbuf)))
            (when (fx>= sl-e (model-n-layers model))
              (s32vector-set! res i nt)
              (vector-set! lrows i logits)
              (u64vector-set! lfnv i fnv)
              (when (procedure? on-row-logits)
                (on-row-logits i logits fnv)))))
        (lp (fx+ i 1))))
    (set! (batch-context-spec-op-dispatches bc)
      (+ (batch-context-spec-op-dispatches bc) (* n (max 1 (- sl-e sl-s)))))
    (when (and (> (model-loop-passes model) 1) (> (model-loop-core-start model) 0) (> n 1))
      (set! (batch-context-looped-prelude-skips bc)
        (+ (batch-context-looped-prelude-skips bc) (- n 1))))
    n))

(def (batch-exec! model bc _det)
  (if (or (not (model-instance? model)) (not (batch-context? bc)))
    -1
    (batch-exec-rows-core! model bc 1 #f)))
