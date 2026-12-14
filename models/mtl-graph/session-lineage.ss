;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/session-lineage
;;; Feature:   Model-Session Forced Token Injection, Multi-Slot Metal GDN
;;;            Lineage Pool Snapshot/Rewind, and Role-Boundary External Update
;;;            Injection (`</think><|im_end|>\n<|im_start|>user\n...`).

(import :std/sync/concurrent
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/device-program-waves
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder)

(export
  +session-gdn-pools+
  mtl-graph-session-inject-tokens!
  mtl-graph-session-attach-gdn-pool!
  mtl-graph-session-gdn-pool
  mtl-graph-session-snapshot-slot!
  mtl-graph-session-rewind-slot-with-role-update!)

(def +session-gdn-pools+ (make-concurrent-table 16 eq? eq?-hash))

;; Append forced tokens (e.g., clean `</think>\n\n` or ChatML role-boundary delta)
;; directly into Metal KV+GDN state WITHOUT resetting prefix memory.
(def (mtl-graph-session-inject-tokens! sess forced-toks)
  (if (or (null? forced-toks) (not (vector-ref sess 8)))
    0
    (let* ((g     (vector-ref sess 2))
           (tenc  (vector-ref sess 14))
           (cur   (vector-ref sess 7))
           (seq   (cons cur forced-toks))
           (n     (length seq))
           (n-pf  (- n 1))
           (nops  (gpu-prog-op-count g))
           (pos0  (gpu-prog-pos g))
           (chunk 64)
           (s32   (make-s32vector n 0)))
      (let lp ((xs seq) (i 0))
        (when (< i n)
          (s32vector-set! s32 i (car xs))
          (lp (cdr xs) (+ i 1))))
      (let ((cin  (make-s32vector chunk 0))
            (cout (make-s32vector chunk -1))
            (st4  (make-u32vector 4 0)))
        (let lp ((c0 0))
          (when (< c0 n-pf)
            (let ((cb (min chunk (- n-pf c0))))
              (do ((j 0 (+ j 1))) ((= j cb))
                (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                     (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb (+ pos0 c0) 0 0) -1))
                     (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                     (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                (unless (= r2 0)
                  (error "model-session-inject-tokens!: GPU wave failed" r0 tk r1 r2)))
              (lp (+ c0 cb))))))
      (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
      (vector-set! sess 8 #t)
      (vector-set! sess 9 #f)
      (length forced-toks))))

(def (mtl-graph-session-attach-gdn-pool! sess (slot-cap 4))
  (let ((pool (make-gdn-lineage-pool (vector-ref sess 2) slot-cap)))
    (concurrent-table-set! +session-gdn-pools+ sess pool)
    pool))

(def (mtl-graph-session-gdn-pool sess)
  (or (concurrent-table-ref +session-gdn-pools+ sess #f)
      (mtl-graph-session-attach-gdn-pool! sess 4)))

(def (mtl-graph-session-snapshot-slot! sess (parent-id -1) (epoch 1))
  (let ((pool (mtl-graph-session-gdn-pool sess)))
    (gdn-pool-alloc-and-snapshot! pool parent-id epoch (vector-ref sess 7))))

;; Atomic multi-slot Metal GDN restore + GQA position rewind +
;; ChatML role-boundary external update injection (`</think><|im_end|>\n<|im_start|>user\n...`).
;; Returns `(values rc injected-toks restored-pos restored-epoch)`.
(def (mtl-graph-session-rewind-slot-with-role-update!
       sess encode-text-fn slot-id unified-floor update-text (open-think-after? #f))
  (let ((pool (mtl-graph-session-gdn-pool sess))
        (tok  (vector-ref sess 3)))
    (let-values (((rc rpos rep rtok) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (= rc 0))
        (values rc 0 rpos rep)
        (begin
          (vector-set! sess 7 rtok)
          (vector-set! sess 8 #t)
          (vector-set! sess 9 #f)
          ;; Enforce ChatML role boundary (`qwen35`/`qwen4` special token IDs)
          (let* ((im-s 248045) (im-e 248046) (th-s 248068) (th-e 248069)
                 (nl (encode-text-fn tok "\n")) (nl2 (encode-text-fn tok "\n\n"))
                 (role-ids
                  (append (list th-e im-e) nl (list im-s) (encode-text-fn tok "user\n")
                          (encode-text-fn tok update-text) (list im-e) nl
                          (list im-s) (encode-text-fn tok "assistant\n") (list th-s)
                          (if open-think-after? nl (append nl2 (list th-e) nl2))))
                 (ninj (mtl-graph-session-inject-tokens! sess role-ids)))
            (values 0 ninj rpos rep)))))))
