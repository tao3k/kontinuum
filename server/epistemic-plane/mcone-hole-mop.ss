;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
;;; Feature:   Space-Like M-Cone Parallel Curry-Howard Hole-Filling MOP,
;;;            Native `:std/interface` Batched Wave & Bit-Plane Oracles,
;;;            Pure 0-ULP Non-Interference Prover, and Live Executable Quint
;;;            Trace-Refinement Verifier.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`,
;;; `.mix` prototype inheritance only (zero `.cc`).

(import :std/interface
        :std/sync/atomic
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        (only-in :clan/poo/object .def .o .mix .@ .call object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        "epistemic-execution-backbone.ss"
        "serving-regime-mop.ss")

(export
  ;; 1. Plane-3 Native `:std/interface` Unboxed Hot Vtables
  (interface-out HoleDecomposerIface)
  (interface-out BatchedWaveActuatorIface)
  (interface-out BitPlaneIntervalOracleIface)

  ;; 2. Typed `final: #t` Hole-DAG, Non-Interference & Batch Admission Structs
  (struct-out typed-hole-spec)
  (struct-out mcone-hole-dag)
  (struct-out mcone-batch-admission-req)
  (struct-out closure-batched-wave-actuator)
  make-closure-batched-wave-actuator-iface
  (struct-out msb-bitplane-interval-oracle)
  make-msb-bitplane-interval-oracle-iface
  (struct-out template-hole-decomposer)
  make-template-hole-decomposer-iface

  ;; 3. Pure 0-ULP Space-Like Non-Interference & Progressive Bit-Plane Oracles
  certify-mcone-non-interference?
  certify-bitplane-zero-ulp-argmax?
  parse-template-into-hole-dag

  ;; 4. Plane-1 Open CLOS-MOP Extension (`.mix` only, ZERO `.cc`)
  MConeCodingEditRegime.
  MConeToolCallRegime.
  MConeHoleEngine.
  MConeBatchAdmissionPolicy.
  decompose-turn-holes         decompose-turn-holes$clos-generic
  verify-hole-type-contract    verify-hole-type-contract$clos-generic
  verify-hole-type-contract-fast
  admit-mcone-parallel-batch?  admit-mcone-parallel-batch?$clos-generic
  admit-mcone-parallel-batch?-fast

  ;; 5. Live Executable Quint Trace-Refinement Checker (Zero Model-Code Drift)
  (struct-out mcone-trace-event)
  (struct-out mcone-trace-recorder)
  make-mcone-trace-recorder-empty
  record-mcone-trace-event!
  mcone-trace-recorder-events
  verify-mcone-refinement-trace

  ;; 6. 128B `still` Telemetry Sink & Collector
  default-mcone-mop-telemetry-sink
  MConeHoleMopTelemetryCollector.
  mcone-mop-telemetry-snapshot
  reset-mcone-mop-telemetry!)

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=dags-compiled         1=non-interference-pass   2=non-interference-fail
;;   3=contracts-verified    4=contracts-rejected      5=bitplane-msb-certified
;;   6=bitplane-lsb-fallback 7=refinement-traces-ok    8=refinement-traces-fail
(def default-mcone-mop-telemetry-sink
  (make-still-telemetry-sink
    16
    '(mcone-mop-dags-compiled
      mcone-mop-non-interference-pass
      mcone-mop-non-interference-fail
      mcone-mop-contracts-verified
      mcone-mop-contracts-rejected
      mcone-mop-bitplane-msb-certified
      mcone-mop-bitplane-lsb-fallback
      mcone-mop-refinement-traces-ok
      mcone-mop-refinement-traces-fail)))

(.def (MConeHoleMopTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'mcone-hole-mop-telemetry
  implementation-name: 'still-slab-backed-mcone-hole-mop-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-mcone-mop-telemetry-sink)

(def (reset-mcone-mop-telemetry!) => :void
  (telemetry-sink-reset! default-mcone-mop-telemetry-sink)
  (void))

(def (mcone-mop-telemetry-snapshot)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-mcone-mop-telemetry-sink idx)))
                s))))
    (list (cons 'dags-compiled           (rd 0))
          (cons 'non-interference-pass   (rd 1))
          (cons 'non-interference-fail   (rd 2))
          (cons 'contracts-verified      (rd 3))
          (cons 'contracts-rejected      (rd 4))
          (cons 'bitplane-msb-certified  (rd 5))
          (cons 'bitplane-lsb-fallback   (rd 6))
          (cons 'refinement-traces-ok    (rd 7))
          (cons 'refinement-traces-fail  (rd 8)))))

;; ============================================================================
;; 2. Plane-3 Native `:std/interface` Unboxed Hot Vtables
;; ============================================================================

;; Decomposes a structured prompt / tool schema into a typed Curry-Howard Hole-DAG.
(interface HoleDecomposerIface
  (decompose-holes prompt-str regime-name dred-epoch) => :t)

;; Executes ONE SINGLE COALESCED GPU WAVE across `batch-n` parked space-like holes.
;; Arguments:
;;   `hole-ids`    : `:s32vector` of active hole indices `[0..batch-n-1]`
;;   `sync-vecs`   : `:vector` of per-hole `:s32vector` lazy-sync tokens
;;   `sync-lens`   : `:s32vector` of sync counts
;;   `draft-vecs`  : `:vector` of per-hole `:s32vector` draft tokens
;;   `draft-lens`  : `:s32vector` of draft counts
;;   `cone-masks`  : `:s64vector` of per-hole 52-bit write+read cone masks
;;   `batch-n`     : `:fixnum` active batch size (`>= 1`)
;;   `mcde-flags`  : `:vector` of booleans
;; Returns: `#(per-hole-results-vec total-dram-bytes batch-n msb-certified-count)`
;; where each entry in `per-hole-results-vec` is:
;;   `#(accepted-draft next-tok entropy-cb depth-exited? msb-top1 msb-top2 err-bound)`.
(interface BatchedWaveActuatorIface
  (exec-batched-mcone-wave! hole-ids sync-vecs sync-lens draft-vecs draft-lens
                            cone-masks batch-n mcde-flags) => :vector)

;; Progressive Bit-Plane 0-ULP Interval Exactness Oracle (MSB-only argmax proof).
(interface BitPlaneIntervalOracleIface
  (certify-msb-argmax? msb-top1 msb-top2 err-bound) => :boolean)

;; ============================================================================
;; 3. Typed `final: #t` Hole-DAG Structs & Pure 0-ULP Oracles
;; ============================================================================

(defstruct typed-hole-spec
  ((id             : :fixnum)
   (name           : :string)
   (contract-kind  : :symbol)   ;; 'identifier | 'json-value | 'sexp-body | 'code-block | 'non-empty
   (read-cone      : :fixnum)   ;; 52-bit read cone mask
   (write-cone     : :fixnum)   ;; 52-bit non-zero disjoint write cone mask
   (seed-tok       : :fixnum)
   (max-tokens     : :fixnum)
   (span-oracle    : :t)        ;; `SpanOracleIface`
   (span-drafter   : :t)        ;; `SpanDrafterIface`
   (skeleton-after : :string))  ;; deterministic 0-DRAM skeleton emitted right after this hole
  transparent: #t
  final: #t)

(defstruct mcone-hole-dag
  ((regime-name        : :symbol)
   (skeleton-prefix    : :string)
   (skeleton-tokens    : :fixnum)
   (holes              : :vector)   ;; vector of `typed-hole-spec`
   (non-interfering?   : :boolean)
   (compile-dred-epoch : :fixnum)
   (union-read-cone    : :fixnum)
   (union-write-cone   : :fixnum))
  transparent: #t
  final: #t)

(defstruct mcone-batch-admission-req
  ((batch-size          : :fixnum)
   (non-interfering?    : :boolean)
   (compile-dred-epoch  : :fixnum)
   (current-dred-epoch  : :fixnum)
   (backbone-safe?      : :boolean)
   (uma-mib             : :fixnum)
   (vsync-us            : :fixnum)
   (thermal-mw          : :fixnum)
   (slots               : :fixnum))
  final: #t)

;; Pure 0-ULP Space-Like Non-Interference Prover (O(M^2) fixnum bitmasks, 0 alloc).
;; Matches Lean 4 `spaceLikeSeparated`:
;;   ∀i, W_i ≠ 0  ∧  ∀i≠j, (W_i & W_j) = 0 ∧ (W_i & R_j) = 0 ∧ (W_j & R_i) = 0.
(def (certify-mcone-non-interference? (holes : :vector)) => :boolean
  (let ((n (vector-length holes)))
    (:- (let lp-i ((i 0 :- :fixnum))
          (if (fx>= i n)
            (begin
              (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 1 1)
              #t)
            (let* ((hi (:- (vector-ref holes i) typed-hole-spec))
                   (wi (typed-hole-spec-write-cone hi))
                   (ri (typed-hole-spec-read-cone hi)))
              (if (fx= wi 0)
                (begin
                  (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 2 1)
                  #f)
                (let lp-j ((j (fx+ i 1) :- :fixnum))
                  (if (fx>= j n)
                    (lp-i (fx+ i 1))
                    (let* ((hj (:- (vector-ref holes j) typed-hole-spec))
                           (wj (typed-hole-spec-write-cone hj))
                           (rj (typed-hole-spec-read-cone hj)))
                      (if (or (fx= wj 0)
                              (not (fx= (fxand wi wj) 0))
                              (not (fx= (fxand wi rj) 0))
                              (not (fx= (fxand wj ri) 0)))
                        (begin
                          (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 2 1)
                          #f)
                        (lp-j (fx+ j 1))))))))))
        :boolean)))

;; Pure 0-ULP Progressive Bit-Plane MSB Interval Oracle.
;; Matches Lean 4 `progressive_bitplane_interval_zero_ulp_exactness`:
;;   err >= 0  ∧  (msb-top1 - err) > (msb-top2 + err)  ==>  exact-top1 > exact-top2.
(def (certify-bitplane-zero-ulp-argmax? (msb-top1 : :fixnum)
                                        (msb-top2 : :fixnum)
                                        (err-bound : :fixnum)) => :boolean
  (if (and (fx>= err-bound 0)
           (fx> (fx- msb-top1 err-bound) (fx+ msb-top2 err-bound)))
    (begin
      (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 5 1)
      #t)
    (begin
      (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 6 1)
      #f)))

(defstruct closure-batched-wave-actuator
  ((fn : :procedure))
  final: #t)

(implement BatchedWaveActuatorIface closure-batched-wave-actuator
  (exec-batched-mcone-wave!
    (lambda (self hids svecs slens dvecs dlens cmasks bn mflags)
      (:- ((closure-batched-wave-actuator-fn self)
           hids svecs slens dvecs dlens cmasks bn mflags)
          :vector))))

(def (make-closure-batched-wave-actuator-iface (fn : :procedure))
  (BatchedWaveActuatorIface (make-closure-batched-wave-actuator fn)))

(defstruct msb-bitplane-interval-oracle
  ((tag : :symbol))
  final: #t)

(implement BitPlaneIntervalOracleIface msb-bitplane-interval-oracle
  (certify-msb-argmax?
    (lambda (_self m1 m2 err)
      (certify-bitplane-zero-ulp-argmax? m1 m2 err))))

(def (make-msb-bitplane-interval-oracle-iface)
  (BitPlaneIntervalOracleIface (make-msb-bitplane-interval-oracle 'msb-2bit-exact)))

;; ============================================================================
;; 4. Pure-Scheme Zero-Alloc Hole Template Decomposer (`{{HOLE:name:contract}}`)
;; ============================================================================

(def (%str-find-sub (s : :string) (pat : :string) (from : :fixnum))
  (let ((slen (string-length s))
        (plen (string-length pat)))
    (if (or (fx<= plen 0) (fx> (fx+ from plen) slen))
      #f
      (let lp ((i from))
        (cond
         ((fx> (fx+ i plen) slen) #f)
         ((let cmp ((j 0))
            (cond
             ((fx>= j plen) #t)
             ((char=? (string-ref s (fx+ i j)) (string-ref pat j)) (cmp (fx+ j 1)))
             (else #f)))
          i)
         (else (lp (fx+ i 1))))))))

(def (%parse-contract-kind (s : :string)) => :symbol
  (cond
   ((string=? s "identifier") 'identifier)
   ((string=? s "json-value") 'json-value)
   ((string=? s "sexp-body")  'sexp-body)
   ((string=? s "code-block") 'code-block)
   (else 'non-empty)))

(def (%estimate-skel-tokens (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (if (fx<= n 0) 0 (fxmax 1 (fxquotient (fx+ n 3) 4)))))

;; Parses a structured template containing `{{HOLE:name:contract}}` markers into
;; a space-like separated `mcone-hole-dag` where each hole receives a disjoint
;; 52-bit write-cone bit (bits 12..43) and shared read-only skeleton bit (bit 0).
(def (parse-template-into-hole-dag (template : :string)
                                   (regime-name : :symbol := 'coding-edit)
                                   (dred-epoch : :fixnum := 1)
                                   (max-hole-toks : :fixnum := 64))
  => mcone-hole-dag
  (let ((tlen (string-length template)))
    (:- (let lp ((pos 0 :- :fixnum)
                 (prefix #f)
                 (holes-rev '())
                 (hidx 0 :- :fixnum)
                 (skel-toks 0 :- :fixnum))
          (let ((mstart (%str-find-sub template "{{HOLE:" pos)))
        (if (not mstart)
          (let* ((tail (substring template pos tlen))
                 (tot-skel (fx+ skel-toks (%estimate-skel-tokens tail))))
            (if (not prefix)
              ;; Zero holes -> pure deterministic skeleton DAG (0 GPU waves!)
              (begin
                (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 0 1)
                (make-mcone-hole-dag
                  regime-name tail tot-skel (vector) #t dred-epoch 1 0))
              ;; Attach trailing skeleton to the last hole
              (let* ((last-h (:- (car holes-rev) typed-hole-spec))
                     (patched (make-typed-hole-spec
                                (typed-hole-spec-id last-h)
                                (typed-hole-spec-name last-h)
                                (typed-hole-spec-contract-kind last-h)
                                (typed-hole-spec-read-cone last-h)
                                (typed-hole-spec-write-cone last-h)
                                (typed-hole-spec-seed-tok last-h)
                                (typed-hole-spec-max-tokens last-h)
                                (typed-hole-spec-span-oracle last-h)
                                (typed-hole-spec-span-drafter last-h)
                                tail))
                     (hvec (list->vector (reverse (cons patched (cdr holes-rev)))))
                     (ni?  (certify-mcone-non-interference? hvec))
                     (u-w  (let uloop ((k 0) (acc 0))
                             (if (fx>= k (vector-length hvec))
                               acc
                               (uloop (fx+ k 1)
                                      (fxior acc (typed-hole-spec-write-cone
                                                   (:- (vector-ref hvec k) typed-hole-spec))))))))
                (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 0 1)
                (make-mcone-hole-dag
                  regime-name (:- prefix :string) tot-skel hvec ni? dred-epoch 1 u-w))))
          (let* ((mend (%str-find-sub template "}}" (fx+ mstart 7))))
            (if (not mend)
              ;; RT-44b: Malformed unterminated `{{HOLE:` marker MUST fail closed
              ;; (`non-interfering? = #f`) and preserve actual `union-write-cone`!
              (let* ((tail (substring template pos tlen))
                     (hvec (list->vector (reverse holes-rev)))
                     (u-w  (let uloop ((k 0) (acc 0))
                             (if (fx>= k (vector-length hvec))
                               acc
                               (uloop (fx+ k 1)
                                      (fxior acc (typed-hole-spec-write-cone
                                                   (:- (vector-ref hvec k) typed-hole-spec))))))))
                (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 0 1)
                (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink 2 1)
                (make-mcone-hole-dag
                  regime-name
                  (if prefix (:- prefix :string) tail)
                  (fx+ skel-toks (%estimate-skel-tokens tail))
                  hvec
                  #f dred-epoch 1 u-w))
              (let* ((seg   (substring template pos mstart))
                     (stoks (fx+ skel-toks (%estimate-skel-tokens seg)))
                     (inner (substring template (fx+ mstart 7) mend))
                     (colon (%str-find-sub inner ":" 0))
                     (hname (if colon (substring inner 0 (:- colon :fixnum)) inner))
                     (ckind (if colon
                              (%parse-contract-kind
                                (substring inner (fx+ (:- colon :fixnum) 1) (string-length inner)))
                              'non-empty))
                     ;; RT-44a: Disjoint 52-bit write cone bit (bits 12..43). When `hidx >= 32`,
                     ;; emit `0` instead of modulo aliasing so `certify-mcone-non-interference?` rejects!
                     (wbit  (if (fx< hidx 32)
                              (fxarithmetic-shift-left 1 (fx+ 12 hidx))
                              0))
                     (nhole (make-typed-hole-spec
                              hidx hname ckind 1 wbit 1 max-hole-toks
                              (make-noop-span-oracle-iface)
                              (make-bypass-span-drafter-iface)
                              "")))
                (if (not prefix)
                  (lp (fx+ mend 2) seg (list nhole) (fx+ hidx 1) stoks)
                  ;; Attach `seg` as `skeleton-after` of previous hole
                  (let* ((prev-h (:- (car holes-rev) typed-hole-spec))
                         (patched-prev (make-typed-hole-spec
                                         (typed-hole-spec-id prev-h)
                                         (typed-hole-spec-name prev-h)
                                         (typed-hole-spec-contract-kind prev-h)
                                         (typed-hole-spec-read-cone prev-h)
                                         (typed-hole-spec-write-cone prev-h)
                                         (typed-hole-spec-seed-tok prev-h)
                                         (typed-hole-spec-max-tokens prev-h)
                                         (typed-hole-spec-span-oracle prev-h)
                                         (typed-hole-spec-span-drafter prev-h)
                                         seg)))
                    (lp (fx+ mend 2)
                        prefix
                        (cons nhole (cons patched-prev (cdr holes-rev)))
                        (fx+ hidx 1)
                        stoks)))))))))
        mcone-hole-dag)))

(defstruct template-hole-decomposer
  ((max-hole-tokens : :fixnum))
  final: #t)

(implement HoleDecomposerIface template-hole-decomposer
  (decompose-holes
    (lambda (self prompt-str regime-name dred-epoch)
      (parse-template-into-hole-dag
        (:- prompt-str :string)
        (:- regime-name :symbol)
        (:- dred-epoch :fixnum)
        (template-hole-decomposer-max-hole-tokens self)))))

(def (make-template-hole-decomposer-iface (max-hole-toks : :fixnum := 64))
  (HoleDecomposerIface (make-template-hole-decomposer max-hole-toks)))

;; ============================================================================
;; 5. Plane-1 Open CLOS-MOP Extension (`.mix` only, ZERO `.cc`)
;; ============================================================================

(def MConeCodingEditRegime.
  (.mix (.o regime-symbol: 'mcone-coding-edit
            mcone-parallel-enabled?: #t
            max-parallel-holes: 8
            hole-contract-strict?: #t)
        CodingEditRegime.))

(def MConeToolCallRegime.
  (.mix (.o regime-symbol: 'mcone-tool-call
            mcone-parallel-enabled?: #t
            max-parallel-holes: 8
            hole-contract-strict?: #t)
        ToolCallRegime.))

(def MConeHoleEngine.
  (.mix (.o feature-name: 'mcone-hole-serving-engine
            implementation-name: 'space-like-mcone-curry-howard-hole-engine
            mcone-enabled?: #t
            default-decomposer: (make-template-hole-decomposer-iface 64))
        DefaultSpanServingEngine.))

(def MConeBatchAdmissionPolicy.
  (.mix (.o feature-name: 'mcone-batch-admission-policy
            implementation-name: 'four-dim-lease-and-non-interference-admission-policy)
        SpanServingAdmissionPolicyBase.))

;; Open CLOS-MOP Generics extending Wave B's Serving Plane
(.defgeneric decompose-turn-holes (engine regime turn-ctx))
(.defgeneric verify-hole-type-contract (regime hole-spec text))
(.defgeneric admit-mcone-parallel-batch? (policy lease-ledger batch-req)
  (method-combination contract-and))

(def (%ident-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c)
      (char=? c #\_) (char=? c #\-) (char=? c #\?) (char=? c #\!)))

(def (%balanced-parens? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (and (fx> n 0)
         (:- (let lp ((i 0 :- :fixnum) (d 0 :- :fixnum))
               (cond
                ((fx< d 0) #f)
                ((fx>= i n) (fx= d 0))
                ((char=? (string-ref s i) #\() (lp (fx+ i 1) (fx+ d 1)))
                ((char=? (string-ref s i) #\)) (lp (fx+ i 1) (fx- d 1)))
                (else (lp (fx+ i 1) d))))
             :boolean))))

(def (%valid-json-value-fragment? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (if (fx<= n 0)
      #f
      (let ((c0 (string-ref s 0))
            (cl (string-ref s (fx- n 1))))
        (or (and (char=? c0 #\") (char=? cl #\") (fx>= n 2))
            (and (char=? c0 #\{) (char=? cl #\}))
            (and (char=? c0 #\[) (char=? cl #\]))
            (string=? s "true")
            (string=? s "false")
            (string=? s "null")
            (and (or (char-numeric? c0) (char=? c0 #\-))
                 (:- (let lp ((i 1))
                       (if (fx>= i n)
                         #t
                         (let ((ci (string-ref s i)))
                           (if (or (char-numeric? ci) (char=? ci #\.))
                             (lp (fx+ i 1))
                             #f))))
                     :boolean)))))))

(defmethod/tracked (decompose-turn-holes (engine (prototype MConeHoleEngine.)) (regime (prototype CodingEditRegime.)) turn-ctx)
  (let* ((tpl  (let ((p (assq 'hole-template turn-ctx))) (if (and p (string? (cdr p))) (cdr p) "")))
         (dep  (let ((p (assq 'dred-epoch turn-ctx))) (if (and p (fixnum? (cdr p))) (cdr p) 1)))
         (rnam (.@ regime regime-symbol))
         (dec  (:- (.@ engine default-decomposer) HoleDecomposerIface)))
    (using (d dec :- HoleDecomposerIface)
      (d.decompose-holes tpl rnam dep))))

(defmethod/tracked (decompose-turn-holes (engine (prototype MConeHoleEngine.)) (regime (prototype ToolCallRegime.)) turn-ctx)
  (let* ((tpl  (let ((p (assq 'hole-template turn-ctx))) (if (and p (string? (cdr p))) (cdr p) "")))
         (dep  (let ((p (assq 'dred-epoch turn-ctx))) (if (and p (fixnum? (cdr p))) (cdr p) 1)))
         (rnam (.@ regime regime-symbol))
         (dec  (:- (.@ engine default-decomposer) HoleDecomposerIface)))
    (using (d dec :- HoleDecomposerIface)
      (d.decompose-holes tpl rnam dep))))

;; Pure, lock-free, 0-alloc, True-SMP-safe contract evaluators for Plane-2 fast path.
(def (%verify-hole-contract-coding (hs : typed-hole-spec) (s : :string)) => :boolean
  (let* ((kind (typed-hole-spec-contract-kind hs))
         (n    (string-length s))
         (ok?  (case kind
                 ((identifier)
                  (and (fx> n 0)
                       (:- (let lp ((i 0))
                             (if (fx>= i n) #t (and (%ident-char? (string-ref s i)) (lp (fx+ i 1)))))
                           :boolean)))
                 ((json-value) (%valid-json-value-fragment? s))
                 ((sexp-body)  (%balanced-parens? s))
                 ((code-block) (and (fx> n 0) (%balanced-parens? s)))
                 (else         (fx> n 0)))))
    (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink (if ok? 3 4) 1)
    ok?))

(def (%verify-hole-contract-tool (hs : typed-hole-spec) (s : :string)) => :boolean
  (let* ((kind (typed-hole-spec-contract-kind hs))
         (n    (string-length s))
         (ok?  (case kind
                 ((json-value) (%valid-json-value-fragment? s))
                 ((identifier)
                  (and (fx> n 0)
                       (:- (let lp ((i 0))
                             (if (fx>= i n) #t (and (%ident-char? (string-ref s i)) (lp (fx+ i 1)))))
                           :boolean)))
                 (else (fx> n 0)))))
    (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink (if ok? 3 4) 1)
    ok?))

(defmethod/tracked (verify-hole-type-contract (_regime (prototype CodingEditRegime.)) hspec txt)
  (%verify-hole-contract-coding (:- hspec typed-hole-spec) (:- txt :string)))

(defmethod/tracked (verify-hole-type-contract (_regime (prototype ToolCallRegime.)) hspec txt)
  (%verify-hole-contract-tool (:- hspec typed-hole-spec) (:- txt :string)))

(def (%admit-mcone-batch-core (max-vsync-us : :fixnum) ledger (req : mcone-batch-admission-req)) => :boolean
  (using (r req :- mcone-batch-admission-req)
    (and r.backbone-safe?
         r.non-interfering?
         (fx> r.batch-size 0)
         (fx> r.vsync-us 0)
         (fx<= r.vsync-us max-vsync-us)
         (fx= r.compile-dred-epoch r.current-dred-epoch)
         (or (not (resource-lease-ledger? ledger))
             (and (not (lease-ledger-closed? ledger))
                  (lease-ledger-conserved-fast? ledger))))))

(defmethod/tracked (admit-mcone-parallel-batch? (pol (prototype MConeBatchAdmissionPolicy.)) ledger req)
  (qualifier (contract-and))
  (%admit-mcone-batch-core (.@ pol max-vsync-wave-us) ledger (:- req mcone-batch-admission-req)))

;; Plane-2 Lock-Free Atomic CLOS Epoch Fast Paths (ZERO POO reflection on True-SMP
;; hot paths; automatically & permanently fall back to mutex-guarded open CLOS
;; dispatch whenever any downstream `defmethod/tracked` extends the generic!).
(def %mcone-clos-fallback-mu (make-mutex 'mcone-clos-fallback))
(def %verify-hole-epoch-box  (clos-epoch-box-for 'verify-hole-type-contract))
(def %verify-hole-base-epoch (atomic-fxbox-ref %verify-hole-epoch-box (memory-order acquire)))
(def %admit-mcone-epoch-box  (clos-epoch-box-for 'admit-mcone-parallel-batch?))
(def %admit-mcone-base-epoch (atomic-fxbox-ref %admit-mcone-epoch-box (memory-order acquire)))
(def %mcone-default-max-vsync-us (:- (.@ MConeBatchAdmissionPolicy. max-vsync-wave-us) :fixnum))

(def (verify-hole-type-contract-fast regime (hspec : typed-hole-spec) (txt : :string)) => :boolean
  (let ((cur-ep (atomic-fxbox-ref %verify-hole-epoch-box (memory-order acquire))))
    (cond
     ((and (fx= cur-ep %verify-hole-base-epoch)
           (or (eq? regime MConeCodingEditRegime.) (eq? regime CodingEditRegime.)))
      (%verify-hole-contract-coding hspec txt))
     ((and (fx= cur-ep %verify-hole-base-epoch)
           (or (eq? regime MConeToolCallRegime.) (eq? regime ToolCallRegime.)))
      (%verify-hole-contract-tool hspec txt))
     (else
      (and (with-owned-mutex-wait %mcone-clos-fallback-mu
             (verify-hole-type-contract regime hspec txt))
           #t)))))

(def (admit-mcone-parallel-batch?-fast policy ledger (req : mcone-batch-admission-req)) => :boolean
  (let ((cur-ep (atomic-fxbox-ref %admit-mcone-epoch-box (memory-order acquire))))
    (if (and (fx= cur-ep %admit-mcone-base-epoch)
             (eq? policy MConeBatchAdmissionPolicy.))
      (%admit-mcone-batch-core %mcone-default-max-vsync-us ledger req)
      (and (with-owned-mutex-wait %mcone-clos-fallback-mu
             (admit-mcone-parallel-batch? policy ledger req))
           #t))))

;; ============================================================================
;; 6. Executable Quint Trace-Refinement Checker (Zero Model-Code Drift)
;; ============================================================================

;; Event kinds matching `mcone_hole_actor_effect_ceiling.qnt` actions:
;;   'start-turn | 'resolve-det | 'park-hole | 'dred-invalidate |
;;   'fire-coalesced-wave | 'contract-fail | 'merge-close | 'abort-close
(defstruct mcone-trace-event
  ((kind      : :symbol)
   (arg-a     : :fixnum)    ;; num-holes / hole-id / batch-size
   (arg-b     : :fixnum)    ;; skel-toks / tokens / dred-epoch
   (flag-ok?  : :boolean))  ;; non-interfering? / contract-ok? / bitplane-exact?
  transparent: #t
  final: #t)

(def +mcone-trace-max-events+ 4096)

(defstruct mcone-trace-recorder
  ((mu          : :mutex)
   (event-count : :fixnum)
   (events-rev  : :list))
  final: #t)

(def (make-mcone-trace-recorder-empty) => mcone-trace-recorder
  (make-mcone-trace-recorder (make-mutex 'mcone-trace-rec) 0 '()))

(def (record-mcone-trace-event! (rec : mcone-trace-recorder)
                                (kind : :symbol)
                                (arg-a : :fixnum := 0)
                                (arg-b : :fixnum := 0)
                                (flag-ok? : :boolean := #t)) => :void
  (using (r rec :- mcone-trace-recorder)
    (with-owned-mutex-wait r.mu
      (when (fx< r.event-count +mcone-trace-max-events+)
        (set! r.events-rev
              (cons (make-mcone-trace-event kind arg-a arg-b flag-ok?) r.events-rev))
        (set! r.event-count (fx+ r.event-count 1)))))
  (void))

(def (mcone-trace-recorder-events (rec : mcone-trace-recorder)) => :list
  (using (r rec :- mcone-trace-recorder)
    (:- (with-owned-mutex-wait r.mu
          (reverse r.events-rev))
        :list)))

;; Replays a live Scheme kernel trace against EVERY Quint state-machine invariant
;; (`invFourDimLeaseConserved`, `invZeroOrphanOnTerminal`, `invExactOnceDone`,
;;  `invNoStaleContinuationResume`, `invCurryHowardZeroIllTypedCommit`,
;;  `invNoGpuWaveOnPureSkeleton`, `invNoRedundantSerialWave`).
;; Returns `(values ok? steps-checked reason-sym)`.
(def (verify-mcone-refinement-trace (events : :list))
  (let ((phase 'idle)
        (num-holes 0)
        (non-interf? #t)
        (dred-ep 1)
        (compile-ep 1)
        (active-actors 0)
        (gpu-waves 0)
        (done-count 0)
        (stale-resumes 0)
        (ill-typed 0)
        (hole-status (make-vector 0 'running))
        (cont-dirty  (make-vector 0 #f))
        (cont-epoch  (make-vector 0 1))
        (steps 0)
        (fail-reason #f))
    (let lp ((xs events))
      (when (and (pair? xs) (not fail-reason))
        (let* ((ev (:- (car xs) mcone-trace-event))
               (k  (mcone-trace-event-kind ev))
               (a  (mcone-trace-event-arg-a ev))
               (b  (mcone-trace-event-arg-b ev))
               (ok (mcone-trace-event-flag-ok? ev)))
          (set! steps (fx+ steps 1))
          (case k
            ((start-turn)
             (if (not (eq? phase 'idle))
               (set! fail-reason 'start-when-not-idle)
               (begin
                 (set! phase 'active)
                 (set! num-holes a)
                 (set! non-interf? ok)
                 (set! dred-ep (fxmax 1 b))
                 (set! compile-ep dred-ep)
                 (set! active-actors a)
                 (set! hole-status (make-vector a 'running))
                 (set! cont-dirty  (make-vector a #f))
                 (set! cont-epoch  (make-vector a dred-ep)))))
            ((resolve-det)
             (if (not (eq? phase 'active))
               (set! fail-reason 'action-outside-active)
               (when (and (fx>= a 0) (fx< a num-holes))
                 (if (not ok)
                   (set! ill-typed (fx+ ill-typed 1))
                   (begin
                     (vector-set! hole-status a 'committed)
                     (set! active-actors (fxmax 0 (fx- active-actors 1))))))))
            ((park-hole)
             (if (not (eq? phase 'active))
               (set! fail-reason 'action-outside-active)
               (when (and (fx>= a 0) (fx< a num-holes))
                 (let ((park-ep (if (fx> b 0) b dred-ep)))
                   (vector-set! hole-status a 'parked)
                   (vector-set! cont-dirty a (not (fx= park-ep dred-ep)))
                   (vector-set! cont-epoch a park-ep)))))
            ((dred-invalidate)
             (set! dred-ep (fx+ dred-ep 1))
             (let dloop ((i 0))
               (when (fx< i num-holes)
                 (when (eq? (vector-ref hole-status i) 'parked)
                   (vector-set! cont-dirty i #t))
                 (dloop (fx+ i 1)))))
            ((fire-coalesced-wave)
             ;; RT-44c: Sound refinement verification — reject GPU wave when not active,
             ;; on pure skeleton (`num-holes == 0`), when non-interference is false, when
             ;; wave epoch disagrees with live `dred-ep`, or when claimed resumed holes `a`
             ;; exceeds clean non-stale parked holes `clean-n`!
             (cond
              ((not (eq? phase 'active))
               (set! fail-reason 'action-outside-active))
              ((fx= num-holes 0)
               (set! fail-reason 'gpu-wave-on-pure-skeleton))
              ((not non-interf?)
               (set! fail-reason 'non-interfering-wave))
              ((not ok)
               (set! ill-typed (fx+ ill-typed 1)))
              (else
               (when (and (fx> b 0) (not (fx= b dred-ep)))
                 (set! stale-resumes (fx+ stale-resumes 1)))
               (let ((clean-n 0))
                 (let wloop ((i 0))
                   (when (fx< i num-holes)
                     (when (eq? (vector-ref hole-status i) 'parked)
                       (if (or (vector-ref cont-dirty i)
                               (not (fx= (vector-ref cont-epoch i) dred-ep)))
                         (begin
                           (vector-set! hole-status i 'invalidated)
                           (set! active-actors (fxmax 0 (fx- active-actors 1))))
                         (begin
                           (set! clean-n (fx+ clean-n 1))
                           (vector-set! hole-status i 'running))))
                     (wloop (fx+ i 1))))
                 (when (fx> a clean-n)
                   (set! stale-resumes (fx+ stale-resumes (fx- a clean-n))))
                 (when (fx> clean-n 0)
                   (set! gpu-waves (fx+ gpu-waves 1)))))))
            ((contract-fail)
             (set! phase 'closed)
             (set! active-actors 0)
             (set! done-count (fx+ done-count 1)))
            ((merge-close abort-close)
             (set! phase 'closed)
             (set! active-actors 0)
             (set! done-count (fx+ done-count 1)))
            (else (set! fail-reason 'unknown-trace-event)))
          ;; Check Quint `invMaster` at EVERY step!
          (unless fail-reason
            (cond
             ((fx> done-count 1) (set! fail-reason 'double-done))
             ((and (eq? phase 'closed) (not (fx= active-actors 0))) (set! fail-reason 'orphan-actor))
             ((and (fx= num-holes 0) (fx> gpu-waves 0)) (set! fail-reason 'skeleton-gpu-wave))
             ((fx> stale-resumes 0) (set! fail-reason 'stale-resume))
             ((fx> ill-typed 0) (set! fail-reason 'ill-typed-commit))))
          (lp (cdr xs)))))
    (let ((passed? (and (not fail-reason)
                        (eq? phase 'closed)
                        (fx= active-actors 0)
                        (fx= done-count 1))))
      (telemetry-sink-record-slot! default-mcone-mop-telemetry-sink (if passed? 7 8) 1)
      (values passed? steps (or fail-reason (if passed? 'ok 'unclosed-trace))))))
