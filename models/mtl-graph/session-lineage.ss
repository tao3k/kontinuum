;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/session-lineage
;;; Feature:   Model-Session Forced Token Injection, Multi-Slot Metal GDN
;;;            Lineage Pool Snapshot/Rewind, and Role-Boundary External Update
;;;            Injection (`</think><|im_end|>\n<|im_start|>user\n...`).

(import :std/sync/concurrent
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder)

(export
  +session-gdn-pools+
  +session-min-vector-len+
  +session-gdn-max-slot-cap+
  +session-inject-chunk-size+
  +chatml-im-start-token+
  +chatml-im-end-token+
  +chatml-think-start-token+
  +chatml-think-end-token+
  mtl-graph-session-vector?
  mtl-graph-session-token-list?
  mtl-graph-session-slot-cap-valid?
  mtl-graph-session-snapshot-args-valid?
  mtl-graph-session-chunk-slices
  mtl-graph-session-build-role-update-tokens
  mtl-graph-session-inject-tokens!
  mtl-graph-session-attach-gdn-pool!
  mtl-graph-session-gdn-pool
  mtl-graph-session-snapshot-slot!
  mtl-graph-session-rewind-slot-with-role-update!)

(def +session-gdn-pools+ (make-concurrent-table 16 eq? eq?-hash))
(def +session-min-vector-len+    15)
(def +session-gdn-max-slot-cap+  64)
(def +session-inject-chunk-size+ 64)
(def +chatml-im-start-token+     248045)
(def +chatml-im-end-token+       248046)
(def +chatml-think-start-token+  248068)
(def +chatml-think-end-token+    248069)

(def (mtl-graph-session-vector? sess) => :boolean
  (if (and (vector? sess)
           (fx>= (vector-length (:- sess :vector)) +session-min-vector-len+))
    #t #f))

(def (mtl-graph-session-token-list? xs) => :boolean
  (if (and (list? xs)
           (let lp ((ys xs))
             (or (null? ys)
                 (and (fixnum? (car ys))
                      (fx>= (:- (car ys) :fixnum) 0)
                      (lp (cdr ys))))))
    #t #f))

(def (mtl-graph-session-slot-cap-valid? slot-cap) => :boolean
  (if (and (fixnum? slot-cap)
           (fx>= (:- slot-cap :fixnum) 1)
           (fx<= (:- slot-cap :fixnum) +session-gdn-max-slot-cap+))
    #t #f))

(def (mtl-graph-session-snapshot-args-valid? parent-id epoch) => :boolean
  (if (and (fixnum? parent-id)
           (fx>= (:- parent-id :fixnum) -1)
           (fixnum? epoch)
           (fx>= (:- epoch :fixnum) 1))
    #t #f))

(def (mtl-graph-session-chunk-slices n-pf (chunk +session-inject-chunk-size+)) => :list
  (unless (and (fixnum? n-pf) (fx>= (:- n-pf :fixnum) 0))
    (error "mtl-graph-session-chunk-slices: n-pf must be non-negative fixnum" n-pf))
  (unless (and (fixnum? chunk) (fx> (:- chunk :fixnum) 0))
    (error "mtl-graph-session-chunk-slices: chunk must be positive fixnum" chunk))
  (:- (let lp ((c0 0) (acc '()))
        (if (fx>= c0 n-pf)
          (reverse acc)
          (let ((cb (fxmin chunk (fx- n-pf c0))))
            (lp (fx+ c0 cb) (cons (cons c0 cb) acc)))))
      :list))

(def (mtl-graph-session-build-role-update-tokens
       tok encode-text-fn update-text (open-think-after? #f)) => :list
  (unless (procedure? encode-text-fn)
    (error "mtl-graph-session-build-role-update-tokens: encode-text-fn must be procedure"
           encode-text-fn))
  (unless (string? update-text)
    (error "mtl-graph-session-build-role-update-tokens: update-text must be string"
           update-text))
  (unless (boolean? open-think-after?)
    (error "mtl-graph-session-build-role-update-tokens: open-think-after? must be boolean"
           open-think-after?))
  (let* ((nl     (encode-text-fn tok "\n"))
         (nl2    (encode-text-fn tok "\n\n"))
         (usr    (encode-text-fn tok "user\n"))
         (upd    (encode-text-fn tok update-text))
         (asst   (encode-text-fn tok "assistant\n"))
         (role-ids
           (append (list +chatml-think-end-token+ +chatml-im-end-token+)
                   nl
                   (list +chatml-im-start-token+)
                   usr upd
                   (list +chatml-im-end-token+)
                   nl
                   (list +chatml-im-start-token+)
                   asst
                   (list +chatml-think-start-token+)
                   (if open-think-after?
                     nl
                     (append nl2 (list +chatml-think-end-token+) nl2)))))
    (unless (mtl-graph-session-token-list? role-ids)
      (error "mtl-graph-session-build-role-update-tokens: encoder produced invalid token IDs"
             role-ids))
    (:- role-ids :list)))

;; Append forced tokens (e.g., clean `</think>\n\n` or ChatML role-boundary delta)
;; directly into Metal KV+GDN state WITHOUT resetting prefix memory.
(def (mtl-graph-session-inject-tokens! sess forced-toks)
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-inject-tokens!: invalid session vector" sess))
  (unless (mtl-graph-session-token-list? forced-toks)
    (error "mtl-graph-session-inject-tokens!: forced-toks must be non-negative fixnum list"
           forced-toks))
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
           (chunk +session-inject-chunk-size+)
           (s32   (make-s32vector n 0)))
      (let lp ((xs seq) (i 0))
        (when (< i n)
          (s32vector-set! s32 i (car xs))
          (lp (cdr xs) (+ i 1))))
      (let ((cin  (make-s32vector chunk 0))
            (cout (make-s32vector chunk -1))
            (st4  (make-u32vector 4 0)))
        (for-each
          (lambda (sl)
            (let ((c0 (car sl))
                  (cb (cdr sl)))
              (do ((j 0 (+ j 1))) ((= j cb))
                (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                     (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb (+ pos0 c0) 0 0) -1))
                     (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                     (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                (unless (= r2 0)
                  (error "model-session-inject-tokens!: GPU wave failed" r0 tk r1 r2)))))
          (mtl-graph-session-chunk-slices n-pf chunk)))
      (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
      (vector-set! sess 8 #t)
      (vector-set! sess 9 #f)
      (length forced-toks))))

(def (mtl-graph-session-attach-gdn-pool! sess (slot-cap 4))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-attach-gdn-pool!: invalid session vector" sess))
  (unless (mtl-graph-session-slot-cap-valid? slot-cap)
    (error "mtl-graph-session-attach-gdn-pool!: slot-cap must be in [1, 64]" slot-cap))
  (let ((pool (make-gdn-lineage-pool (vector-ref sess 2) slot-cap)))
    (concurrent-table-set! +session-gdn-pools+ sess pool)
    pool))

(def (mtl-graph-session-gdn-pool sess)
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-gdn-pool: invalid session vector" sess))
  (or (concurrent-table-ref +session-gdn-pools+ sess #f)
      (mtl-graph-session-attach-gdn-pool! sess 4)))

(def (mtl-graph-session-snapshot-slot! sess (parent-id -1) (epoch 1))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-snapshot-slot!: invalid session vector" sess))
  (unless (mtl-graph-session-snapshot-args-valid? parent-id epoch)
    (error "mtl-graph-session-snapshot-slot!: invalid parent-id/epoch" parent-id epoch))
  (let ((pool (mtl-graph-session-gdn-pool sess)))
    (gdn-pool-alloc-and-snapshot! pool parent-id epoch (vector-ref sess 7))))

;; Atomic multi-slot Metal GDN restore + GQA position rewind +
;; ChatML role-boundary external update injection (`</think><|im_end|>\n<|im_start|>user\n...`).
;; Returns `(values rc injected-toks restored-pos restored-epoch)`.
(def (mtl-graph-session-rewind-slot-with-role-update!
       sess encode-text-fn slot-id unified-floor update-text (open-think-after? #f))
  (unless (mtl-graph-session-vector? sess)
    (error "mtl-graph-session-rewind-slot-with-role-update!: invalid session vector" sess))
  (unless (procedure? encode-text-fn)
    (error "mtl-graph-session-rewind-slot-with-role-update!: encode-text-fn must be procedure"
           encode-text-fn))
  (unless (and (fixnum? slot-id) (fx>= (:- slot-id :fixnum) 0))
    (error "mtl-graph-session-rewind-slot-with-role-update!: slot-id must be non-negative fixnum"
           slot-id))
  (unless (and (fixnum? unified-floor) (fx>= (:- unified-floor :fixnum) 0))
    (error "mtl-graph-session-rewind-slot-with-role-update!: unified-floor must be non-negative fixnum"
           unified-floor))
  (unless (string? update-text)
    (error "mtl-graph-session-rewind-slot-with-role-update!: update-text must be string"
           update-text))
  (unless (boolean? open-think-after?)
    (error "mtl-graph-session-rewind-slot-with-role-update!: open-think-after? must be boolean"
           open-think-after?))
  (let ((pool (mtl-graph-session-gdn-pool sess))
        (tok  (vector-ref sess 3)))
    (let-values (((rc rpos rep rtok) (gdn-pool-restore-slot! pool slot-id unified-floor)))
      (if (not (= rc 0))
        (values rc 0 rpos rep)
        (begin
          (vector-set! sess 7 rtok)
          (vector-set! sess 8 #t)
          (vector-set! sess 9 #f)
          (let* ((role-ids
                   (mtl-graph-session-build-role-update-tokens
                     tok encode-text-fn update-text open-think-after?))
                 (ninj (mtl-graph-session-inject-tokens! sess role-ids)))
            (values 0 ninj rpos rep)))))))
