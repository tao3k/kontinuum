;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Columnar Super32 Exact Interval Attention Pruner & Canonical 6-Field 3-Repo
;;; Interop Frame Codec (`server/actor-protocol/epistemic-mmu-frame.ss`,
;;; REQ-EMMU-10 & REQ-EMMU-11, ADR-0081):
;;;   - Typed True-SMP wrappers for `kont_emmu_super32_*` NEON/Scalar pruner.
;;;   - Canonical 6-field cross-repo frame contract shared across Kontinuum,
;;;     Marlin Agent Core, and Weaver:
;;;       (h-spine h-dirty role def-use-spans verified-work-us weaver-domain-tag)

(import :tao3k/kontinuum/csrc/ffi-emmu)

(export (struct-out emmu-super32-slab)
        (struct-out emmu-super32-prune-stats)
        emmu-super32-create
        emmu-super32-close!
        emmu-super32-build-block!
        emmu-super32-prune-neon
        emmu-super32-prune-scalar
        (struct-out emmu-interop-frame)
        emmu-frame-valid?
        emmu-frame->sexp
        sexp->emmu-frame)

;; --- Columnar Super32 Exact Interval Pruner (`REQ-EMMU-10`) ---

(defstruct emmu-super32-slab
  ((ptr             : :t)
   (capacity-blocks : :fixnum)
   (head-dim        : :fixnum))
  transparent: #t
  final: #t)

(defstruct emmu-super32-prune-stats
  ((n-scanned            : :fixnum)
   (n-eligible           : :fixnum)
   (n-kept               : :fixnum)
   (n-pruned             : :fixnum)
   (n-sink-or-local-kept : :fixnum))
  transparent: #t
  final: #t)

(def (emmu-super32-create (capacity-blocks : :fixnum) (head-dim : :fixnum))
  (let ((p (c-kont-emmu-super32-create capacity-blocks head-dim)))
    (unless p (error "emmu-super32-create failed" capacity-blocks head-dim))
    (make-emmu-super32-slab p capacity-blocks head-dim)))

(def (emmu-super32-close! (s : emmu-super32-slab))
  (when (emmu-super32-slab-ptr s)
    (c-kont-emmu-super32-free (emmu-super32-slab-ptr s))
    (emmu-super32-slab-ptr-set! s #f)))

(def (emmu-super32-build-block! (s : emmu-super32-slab) (block-idx : :fixnum)
                                (keys-f32 : :f32vector) (n-tokens : :fixnum)
                                (domain : :fixnum) (seq-ver : :fixnum := 0))
  (unless (= 1 (c-kont-emmu-super32-build-block
                (emmu-super32-slab-ptr s) block-idx keys-f32 n-tokens domain seq-ver))
    (error "emmu-super32-build-block! failed" block-idx n-tokens))
  #t)

(def (%decode-s32-stats (v : :u32vector))
  (make-emmu-super32-prune-stats
   (u32vector-ref v 0) (u32vector-ref v 1) (u32vector-ref v 2)
   (u32vector-ref v 3) (u32vector-ref v 4)))

(def (emmu-super32-prune-neon (s : emmu-super32-slab) (query-f32 : :f32vector)
                              (n-blocks : :fixnum) (req-domain : :fixnum)
                              (n-sink : :fixnum) (n-local : :fixnum)
                              (threshold : :flonum))
  (let ((out-idx (make-u32vector n-blocks 0))
        (out5    (make-u32vector 5 0)))
    (unless (= 1 (c-kont-emmu-super32-prune-neon
                  (emmu-super32-slab-ptr s) query-f32 n-blocks req-domain
                  n-sink n-local threshold out-idx out5))
      (error "emmu-super32-prune-neon failed" n-blocks req-domain))
    (values out-idx (%decode-s32-stats out5))))

(def (emmu-super32-prune-scalar (s : emmu-super32-slab) (query-f32 : :f32vector)
                                (n-blocks : :fixnum) (req-domain : :fixnum)
                                (n-sink : :fixnum) (n-local : :fixnum)
                                (threshold : :flonum))
  (let ((out-idx (make-u32vector n-blocks 0))
        (out5    (make-u32vector 5 0)))
    (unless (= 1 (c-kont-emmu-super32-prune-scalar
                  (emmu-super32-slab-ptr s) query-f32 n-blocks req-domain
                  n-sink n-local threshold out-idx out5))
      (error "emmu-super32-prune-scalar failed" n-blocks req-domain))
    (values out-idx (%decode-s32-stats out5))))

;; --- Canonical 6-Field 3-Repo Interop Frame (`REQ-EMMU-11`) ---

(defstruct emmu-interop-frame
  ((h-spine           : :u8vector)
   (h-dirty           : :u8vector)
   (role              : :fixnum)   ; 0..3
   (def-use-spans     : :list)     ; list of (start-byte . end-byte), sorted, len <= 64
   (verified-work-us  : :fixnum)
   (weaver-domain-tag : :fixnum))
  transparent: #t
  final: #t)

(def (%spans-valid? spans)
  (and (list? spans)
       (<= (length spans) 64)
       (let lp ((xs spans) (prev-end 0))
         (if (null? xs)
           #t
           (let ((p (car xs)))
             (and (pair? p)
                  (fixnum? (car p)) (fixnum? (cdr p))
                  (>= (car p) prev-end)
                  (> (cdr p) (car p))
                  (lp (cdr xs) (cdr p))))))))

(def (emmu-frame-valid? f)
  (and (emmu-interop-frame? f)
       (= (u8vector-length (emmu-interop-frame-h-spine f)) 32)
       (= (u8vector-length (emmu-interop-frame-h-dirty f)) 32)
       (>= (emmu-interop-frame-role f) 0)
       (<= (emmu-interop-frame-role f) 3)
       (%spans-valid? (emmu-interop-frame-def-use-spans f))
       (>= (emmu-interop-frame-verified-work-us f) 0)
       (> (emmu-interop-frame-weaver-domain-tag f) 0)))

(def (emmu-frame->sexp (f : emmu-interop-frame))
  (unless (emmu-frame-valid? f)
    (error "emmu-frame->sexp: invalid canonical 6-field EMMU frame" f))
  `(emmu-frame
    (h-spine           . ,(u8vector->list (emmu-interop-frame-h-spine f)))
    (h-dirty           . ,(u8vector->list (emmu-interop-frame-h-dirty f)))
    (role              . ,(emmu-interop-frame-role f))
    (def-use-spans     . ,(emmu-interop-frame-def-use-spans f))
    (verified-work-us  . ,(emmu-interop-frame-verified-work-us f))
    (weaver-domain-tag . ,(emmu-interop-frame-weaver-domain-tag f))))

(def (sexp->emmu-frame sexp)
  (unless (and (pair? sexp) (eq? (car sexp) 'emmu-frame))
    (error "sexp->emmu-frame: invalid envelope tag"))
  (let* ((al (cdr sexp))
         (field (lambda (k)
                  (let ((p (assq k al)))
                    (unless p (error "sexp->emmu-frame: missing required field" k))
                    (cdr p))))
         (sp (list->u8vector (field 'h-spine)))
         (dr (list->u8vector (field 'h-dirty)))
         (f  (make-emmu-interop-frame
              sp dr (field 'role) (field 'def-use-spans)
              (field 'verified-work-us) (field 'weaver-domain-tag))))
    (unless (emmu-frame-valid? f)
      (error "sexp->emmu-frame: frame failed REQ-EMMU-11 contract validation"))
    f))
