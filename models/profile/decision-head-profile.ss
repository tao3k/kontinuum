;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative POO Model Decision-Head Profile (`models/profile/decision-head-profile.ss`).
;;;
;;; Extends `Models.profile` (`ModelProfile.`) with a strictly typed, composable
;;; POO contract (`DecisionHeadProfileContract`) for non-autoregressive readout /
;;; decision heads bundled alongside any backbone model.
;;;   - ZERO model-specific hardcoded dimensions: `input-dim`, `set-dim`,
;;;     `set-layers`, `set-heads`, `ffn-dim`, and `temperature` resolve
;;;     automatically from `<model-dir>/<config-file>` + `safetensors` header
;;;     shapes, and can be overridden cleanly via `derive-decision-head-profile`.
;;;   - Ordinary backbone models (`Qwen`, `Gemma`, `Llama`) keep
;;;     `decision-head-profile: #f` on `ModelProfile.` with zero overhead.

(import (only-in :clan/poo/object .def .cc .o .@ .mix object? object<-alist)
        (only-in :clan/poo/type define-type Type. Or Exactly Symbol String Bool element?)
        (only-in :clan/poo/types/object-contract ObjectContract. diagnose)
        :std/encoding/json
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-file-exists?) :std/sync/atomic)

(export
  DecisionHeadKindSymbol
  DecisionHeadActivationSymbol
  DecisionHeadProfileContract
  DecisionHeadProfileConfigType
  DecisionHeadProfile.
  LinearProbeDecisionHeadProfile.
  MlpVerifierDecisionHeadProfile.
  +default-option-set-tensor-bindings+
  +default-linear-probe-tensor-bindings+
  +default-mlp-verifier-tensor-bindings+
  derive-decision-head-profile
  decision-head-profile-binding
  resolve-decision-head-profile-from-dir
  decision-head-profile-fault-count
  reset-decision-head-profile-fault-count!)

(def *decision-head-profile-fault-count* (make-atomic-fxbox 0))

(def (decision-head-profile-fault-count) => :fixnum
  (atomic-fxbox-ref *decision-head-profile-fault-count* (memory-order acquire)))

(def (reset-decision-head-profile-fault-count!) => :void
  (atomic-fxbox-set! *decision-head-profile-fault-count* 0 (memory-order release))
  (void))

(def (%decision-head-profile-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *decision-head-profile-fault-count* 1 (memory-order acquire-release))
  #f)

(define-type DecisionHeadKindSymbol
  (Or (Exactly 'option-set-interactor-bilinear)
      (Exactly 'linear-probe)
      (Exactly 'mlp-verifier)))

(define-type DecisionHeadActivationSymbol
  (Or (Exactly 'gelu-exact)
      (Exactly 'silu)
      (Exactly 'relu)))

(define-type (OptPosIntType @ Type.)
  .element?: (lambda (v) (or (not v) (and (fixnum? v) (fx> v 0)))))

(define-type (PosRealType @ Type.)
  .element?: (lambda (v) (and (real? v) (finite? v) (> v 0.0))))

(define-type (TensorBindingsAlistType @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (pair? v)
                    (let lp ((xs v))
                      (if (null? xs) #t
                        (let ((e (car xs)))
                          (and (pair? e) (symbol? (car e)) (string? (cdr e))
                               (lp (cdr xs)))))))))

(def +default-option-set-tensor-bindings+
  '((q-proj-w    . "question_projection.weight")
    (q-proj-b    . "question_projection.bias")
    (o-proj-w    . "option_projection.weight")
    (o-proj-b    . "option_projection.bias")
    (q-compat-w  . "question_compatibility.weight")
    (o-compat-w  . "option_compatibility.weight")
    (block-pfx   . "interactor.blocks.")
    (attn-norm-w . "attention_norm.weight")
    (attn-norm-b . "attention_norm.bias")
    (in-proj-w   . "attention.in_proj_weight")
    (in-proj-b   . "attention.in_proj_bias")
    (out-proj-w  . "attention.out_proj.weight")
    (out-proj-b  . "attention.out_proj.bias")
    (ffn-norm-w  . "ffn_norm.weight")
    (ffn-norm-b  . "ffn_norm.bias")
    (ffn0-w      . "ffn.0.weight")
    (ffn0-b      . "ffn.0.bias")
    (ffn2-w      . "ffn.2.weight")
    (ffn2-b      . "ffn.2.bias")))

(def +default-linear-probe-tensor-bindings+
  '((probe-w . "probe.weight")
    (probe-b . "probe.bias")))

(def +default-mlp-verifier-tensor-bindings+
  '((mlp0-w . "mlp.0.weight")
    (mlp0-b . "mlp.0.bias")
    (mlp2-w . "mlp.2.weight")
    (mlp2-b . "mlp.2.bias")))

(define-type (DecisionHeadGeometryConstraint @ Type.)
  .element?:
  (lambda (v)
    (and (object? v)
         (pair? (.@ v tensor-bindings))
         (let ((d (.@ v set-dim))
               (nh (.@ v set-heads)))
           (or (not d) (not nh) (fx= (fxmodulo d nh) 0))))))

(def DecisionHeadProfileContract
  (.cc ObjectContract.
       identity: 'kontinuum.decision-head-profile
       extra-fields: 'delegate
       constraints: (list DecisionHeadGeometryConstraint)
       responsibilities:
       (.o head-profile-id:  Symbol
           head-kind:        DecisionHeadKindSymbol
           weight-file:      String
           config-file:      String
           calibration-file: String
           input-dim:        OptPosIntType
           set-dim:          OptPosIntType
           set-layers:       OptPosIntType
           set-heads:        OptPosIntType
           ffn-dim:          OptPosIntType
           layer-norm-eps:   PosRealType
           temperature:      PosRealType
           activation:       DecisionHeadActivationSymbol
           tensor-bindings:  TensorBindingsAlistType)))

(define-type (DecisionHeadProfileConfigType @ Type.)
  .element?: (lambda (x) (element? DecisionHeadProfileContract x)))

;; Base declarative POO Decision-Head Profile (`#f` dims auto-resolve from
;; `<model-dir>/<config-file>` and `safetensors` header tensor shapes).
(.def (DecisionHeadProfile. self)
  head-profile-id:  'default-option-set-interactor
  head-kind:        'option-set-interactor-bilinear
  weight-file:      "decision_head.safetensors"
  config-file:      "config.json"
  calibration-file: "calibration.json"
  input-dim:        #f
  set-dim:          #f
  set-layers:       #f
  set-heads:        #f
  ffn-dim:          #f
  layer-norm-eps:   1e-5
  temperature:      1.0
  activation:       'gelu-exact
  tensor-bindings:  +default-option-set-tensor-bindings+)

(.def (LinearProbeDecisionHeadProfile. @ DecisionHeadProfile.)
  head-profile-id:  'default-linear-probe
  head-kind:        'linear-probe
  tensor-bindings:  +default-linear-probe-tensor-bindings+)

(.def (MlpVerifierDecisionHeadProfile. @ DecisionHeadProfile.)
  head-profile-id:  'default-mlp-verifier
  head-kind:        'mlp-verifier
  tensor-bindings:  +default-mlp-verifier-tensor-bindings+)

(def (derive-decision-head-profile base-prof (patch-alist : :list))
  (unless (element? DecisionHeadProfileContract base-prof)
    (error "Invalid base DecisionHeadProfile"
           (diagnose DecisionHeadProfileContract base-prof)))
  (let ((derived (.mix (object<-alist patch-alist) base-prof)))
    (unless (element? DecisionHeadProfileContract derived)
      (error "Derived DecisionHeadProfile violated contract"
             (diagnose DecisionHeadProfileContract derived)))
    derived))

(def (decision-head-profile-binding prof role)
  (let ((p (assq role (.@ prof tensor-bindings))))
    (unless (pair? p)
      (error "DecisionHeadProfile missing tensor binding role" role (.@ prof head-profile-id)))
    (cdr p)))

(def %dhp-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%strip-slash p)
  (let ((n (string-length p)))
    (if (and (fx> n 1) (char=? (string-ref p (fx- n 1)) #\/))
      (substring p 0 (fx- n 1))
      p)))

(def (%read-json-file-opt path)
  (if (not (host-storage-file-exists? path))
    #f
    (with-catch
      %decision-head-profile-record-fault-false!
      (lambda ()
        (let ((txt (host-storage-call-with-input-file path (lambda (p) (read-line p #f)))))
          (and (string? txt)
               (parameterize ((current-json-read-options %dhp-json-opts))
                 (string->json txt))))))))

;; Resolve a concrete `DecisionHeadProfile` from `<model-dir>` by merging
;; `<config-file>` (`hidden_size`, `head.{set_dim,set_layers,set_heads,ffn_dim}`)
;; and `<calibration-file>` (`temperature`) onto `base-prof` without overwriting
;; any explicit non-#f operator overrides already present on `base-prof`.
(def (resolve-decision-head-profile-from-dir model-dir (base-prof DecisionHeadProfile.))
  (let* ((base-dir (%strip-slash model-dir))
         (cfg-obj  (%read-json-file-opt (string-append base-dir "/" (.@ base-prof config-file))))
         (cal-obj  (%read-json-file-opt (string-append base-dir "/" (.@ base-prof calibration-file))))
         (head-obj (and (hash-table? cfg-obj) (hash-get cfg-obj "head")))
         (patch    '()))
    (let ((add-int!
           (lambda (slot val)
             (when (and (integer? val) (> val 0))
               (set! patch (cons (cons slot (inexact->exact val)) patch))))))
      (when (and (not (.@ base-prof input-dim)) (hash-table? cfg-obj))
        (add-int! 'input-dim (or (hash-get cfg-obj "hidden_size")
                                 (and (hash-table? head-obj) (hash-get head-obj "input_dim")))))
      (when (and (not (.@ base-prof set-dim)) (hash-table? head-obj))
        (add-int! 'set-dim (hash-get head-obj "set_dim")))
      (when (and (not (.@ base-prof set-layers)) (hash-table? head-obj))
        (add-int! 'set-layers (hash-get head-obj "set_layers")))
      (when (and (not (.@ base-prof set-heads)) (hash-table? head-obj))
        (add-int! 'set-heads (hash-get head-obj "set_heads")))
      (when (and (not (.@ base-prof ffn-dim)) (hash-table? head-obj))
        (add-int! 'ffn-dim (hash-get head-obj "ffn_dim")))
      (when (hash-table? head-obj)
        (let ((ks (hash-get head-obj "kind"))
              (as (hash-get head-obj "activation")))
          (when (and (string? ks)
                     (member ks '("option-set-interactor-bilinear" "linear-probe" "mlp-verifier")))
            (let ((ksym (string->symbol ks)))
              (set! patch (cons (cons 'head-kind ksym) patch))
              (when (eq? base-prof DecisionHeadProfile.)
                (cond
                  ((eq? ksym 'linear-probe)
                   (set! patch (cons (cons 'tensor-bindings +default-linear-probe-tensor-bindings+) patch)))
                  ((eq? ksym 'mlp-verifier)
                   (set! patch (cons (cons 'tensor-bindings +default-mlp-verifier-tensor-bindings+) patch)))))))
          (when (and (string? as) (member as '("gelu-exact" "silu" "relu")))
            (set! patch (cons (cons 'activation (string->symbol as)) patch)))))
      (when (hash-table? cal-obj)
        (let ((t (hash-get cal-obj "temperature")))
          (when (and (real? t) (finite? t) (> t 0.0))
            (set! patch (cons (cons 'temperature (exact->inexact t)) patch)))))
      (if (null? patch)
        base-prof
        (derive-decision-head-profile base-prof patch)))))
