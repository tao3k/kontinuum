;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract & O(1) Geometry Validators for `Models.gemma`
;;; (`models/gemma/types.ss`).

(import (only-in :clan/poo/object .cc .@ .has? object? force-object)
        (only-in :clan/poo/type define-type Type. Record))
(export GemmaBaseProtoType
        Gemma4ProfileProtoType
        GemmaScopeType
        gemma-profile-spec-coherent?
        gemma-canonical-geometry-lookup
        gemma-global-layer-count
        gemma-sliding-layer-count)

;; Load-time immutable O(1) closed mode sets (zero runtime mutation, lock-free multicore safe).
(def +gemma-residual-mode-set+
  (let ((ht (make-hash-table)))
    (hash-put! ht "standard" #t)
    (hash-put! ht "hc-4stream" #t)
    ht))

(def +gemma-attention-mode-set+
  (let ((ht (make-hash-table)))
    (hash-put! ht "gqa" #t)
    (hash-put! ht "swa-global" #t)
    (hash-put! ht "hybrid-gdn-qsa" #t)
    ht))

(def +gemma-ffn-mode-set+
  (let ((ht (make-hash-table)))
    (hash-put! ht "dense-swiglu" #t)
    (hash-put! ht "parallel-dense-moe-geglu" #t)
    (hash-put! ht "moe-shexp-swiglu" #t)
    ht))

(def +gemma-chat-template-set+
  (let ((ht (make-hash-table)))
    (hash-put! ht "chatml" #t)
    (hash-put! ht "qwen4-chatml" #t)
    (hash-put! ht "gemma4-turn" #t)
    ht))

;; Load-time immutable O(1) `eq?` canonical Gemma-4 geometry LUT:
;; variant-sym -> (layers hidden-dim head-dim sliding-window global-every moe?)
(def +gemma-canonical-profile-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'gemma4-26b-a4b   '(30 2816 256 1024 6 #t))
    (hash-put! ht 'gemma4-31b-dense '(60 5376 256 1024 6 #f))
    ht))

(def (%nonneg-fixnum-list? xs) => :boolean
  (if (and (list? xs)
           (let lp ((ys xs))
             (cond
               ((null? ys) #t)
               ((and (fixnum? (car ys)) (fx>= (car ys) 0)) (lp (cdr ys)))
               (else #f))))
    #t #f))

;; Zero-alloc O(1)-lookup Gemma-family structural & architectural invariant validator.
(def (gemma-profile-spec-coherent? p) => :boolean
  (if (and (object? p)
           (.has? p family) (.has? p arch) (.has? p metadata-prefix)
           (.has? p residual-mode) (.has? p attention-mode) (.has? p ffn-mode)
           (.has? p embed-scale-mode) (.has? p tie-lm-head) (.has? p spm-clean)
           (.has? p default-softcap) (.has? p chat-template)
           (.has? p eos-ids) (.has? p template-tokens)
           (.has? p hc-streams) (.has? p hc-low-rank)
           (.has? p gdn-nk) (.has? p gdn-nv) (.has? p gdn-dk)
           (let ((fam  (.@ p family))
                 (arch (.@ p arch))
                 (pfx  (.@ p metadata-prefix))
                 (rm   (.@ p residual-mode))
                 (am   (.@ p attention-mode))
                 (fm   (.@ p ffn-mode))
                 (esm  (.@ p embed-scale-mode))
                 (tie  (.@ p tie-lm-head))
                 (spm  (.@ p spm-clean))
                 (sc   (.@ p default-softcap))
                 (ct   (.@ p chat-template))
                 (hcs  (.@ p hc-streams))
                 (hcr  (.@ p hc-low-rank))
                 (nk   (.@ p gdn-nk))
                 (nv   (.@ p gdn-nv))
                 (dk   (.@ p gdn-dk)))
             (and (string? fam)  (string=? fam "gemma")
                  (string? arch) (fx> (string-length arch) 0)
                  (string? pfx)  (fx> (string-length pfx) 0)
                  (string? rm)   (hash-get +gemma-residual-mode-set+ rm)
                  (string? am)   (hash-get +gemma-attention-mode-set+ am)
                  (string? fm)   (hash-get +gemma-ffn-mode-set+ fm)
                  (string? esm)  (string=? esm "sqrt-h")
                  (eq? tie #t)
                  (eq? spm #t)
                  (real? sc) (finite? sc) (>= sc 0.0)
                  (string? ct)   (hash-get +gemma-chat-template-set+ ct)
                  (%nonneg-fixnum-list? (.@ p eos-ids))
                  (%nonneg-fixnum-list? (.@ p template-tokens))
                  (fixnum? hcs) (fx> hcs 0)
                  (fixnum? hcr) (fx> hcr 0)
                  (fixnum? nk) (fx> nk 0)
                  (fixnum? nv) (fx> nv 0)
                  (fixnum? dk) (fx> dk 0)
                  (fx= (fxmodulo nv nk) 0))))
    #t #f))

(def (gemma-canonical-geometry-lookup variant-sym)
  (and (symbol? variant-sym)
       (hash-get +gemma-canonical-profile-lut+ variant-sym)))

(def (gemma-global-layer-count (n-layers : :fixnum) (global-every : :fixnum)) => :fixnum
  (unless (and (fx> n-layers 0) (fx> global-every 0) (fx<= global-every n-layers))
    (error "models/gemma/types: invalid sliding/global layer schedule" n-layers global-every))
  (fxquotient n-layers global-every))

(def (gemma-sliding-layer-count (n-layers : :fixnum) (global-every : :fixnum)) => :fixnum
  (fx- n-layers (gemma-global-layer-count n-layers global-every)))

(define-type (GemmaBaseProtoType @ Type.)
  .element?: gemma-profile-spec-coherent?)

(define-type (Gemma4ProfileProtoType @ Type.)
  .element?: (lambda (p)
               (if (and (gemma-profile-spec-coherent? p)
                        (string=? (.@ p arch) "gemma4")
                        (string=? (.@ p attention-mode) "swa-global")
                        (string=? (.@ p chat-template) "gemma4-turn")
                        (pair? (.@ p eos-ids)))
                 #t #f)))

(define-type GemmaScopeType
  (.cc (Record GemmaBase.:     [GemmaBaseProtoType]
               Gemma4Profile.: [Gemma4ProfileProtoType])
       identity: 'models-gemma/scope
       sealed: #t))

(for-each force-object
          (list GemmaBaseProtoType Gemma4ProfileProtoType GemmaScopeType))
