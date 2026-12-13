;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Plan Bytecode, Compute DAG Descriptor, Kernel Dispatch Policy,
;;; Weight Binding Table & Provider Status (`runtime/inference-engine/plan-policy.ss`, ADR-0198).
;;;
;;; Replaces `csrc/core/plan_bytecode.c`, `csrc/core/dag_desc.c`,
;;; `csrc/core/profile_dispatch.c`, `csrc/core/weight_binding.c`,
;;; `csrc/core/frontier_fusion_plan.c`, and `csrc/backends/linear/` with exact
;;; bit-for-bit FNV-1a 64-bit digest and fail-closed custody semantics.

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ fnv64-mix-u8 fnv64-mix-u32)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-read-cstr fnv64-mix-cstr-bounded)
        (only-in :tao3k/kontinuum/compiler/graph-ir/dag-flags
                 +dag-require-0ulp+ +dag-fast-only-flags-mask+ +dag-known-flags-mask+
                 +dag-default-flags+ +dag-scheme-owned+)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/platform-catalog dag-desc-compute-digest-fields)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/profile-bundle register-profile-bundle-kdt-installer!)
        (only-in :tao3k/kontinuum/models/profile/binding-core
                 +universal-default-weight-bindings+ pack-weight-binding-entries-u8
                 weight-binding-entries-digest-fnv64)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-platforms
                 platform-max-batch-cap)
        :tao3k/kontinuum/runtime/inference-engine/dtype-bridge)

(export ;; Weight Binding Table (WBT)
        (struct-out wbt-entry)
        (struct-out wbt-table)
        wbt-pattern-safe?
        wbt-format2
        wbt-digest-fnv64
        wbt-validate?
        wbt-entry-matches-layer?
        wbt-install-u8!
        wbt-active-get
        wbt-active-digest
        wbt-active-generation
        wbt-active-entry-count
        wbt-active-meta-flags
        wbt-reset!
        ;; Kernel Dispatch Policy Table (KDT)
        (struct-out kdt-rule)
        (struct-out kdt-table)
        kdt-digest-fnv64
        kdt-validate?
        kdt-select
        kdt-install-u32!
        kdt-active-select
        kdt-active-digest
        kdt-active-generation
        kdt-active-rule-count
        kdt-reset!
        ;; Scheme Compute DAG Descriptor
        (struct-out dag-desc)
        +dag-require-0ulp+
        +dag-fast-only-mask+
        +dag-known-mask+
        +dag-default-flags+
        +dag-scheme-owned+
        dag-desc-compute-digest
        dag-desc-default
        dag-desc-make
        dag-desc-validate?
        ;; Unbounded Scheme Plan Bytecode Program
        (struct-out plan-op)
        (struct-out plan-program)
        plan-program-compute-digest
        plan-program-validate?
        plan-program-create-from-u32
        ;; Provider Registry Status
        linear-active-provider-name
        linear-active-is-0ulp
        linear-mps-register-external!
        linear-mps-dispatch-count
        linear-mps-fallback-count
        attn-active-provider-name)

;; ============================================================================
;; 1. Weight Binding Table (WBT) — Exact Mirror of `kont_weight_binding.h`
;; ============================================================================

(def +wbt-magic+       #x4B574254)
(def +wbt-version+     1)
(def +wbt-max-entries+ 128)
(def +wbt-pat-max+     96)
(def +wbt-wire-size+   200)
(def +wrole-count+     70)
(def +wfilter-count+   7)
(def +wtrans-count+    9)

(defstruct wbt-entry (role-id layer-filter transform-id flags gguf-pat st-pat) transparent: #t)
(defstruct wbt-table (magic version entry-count generation meta-flags digest-fnv64 entries) transparent: #t)

(def (wbt-pattern-safe? pat max-ph)
  (and (string? pat)
       (let ((len (string-length pat)))
         (and (< len +wbt-pat-max+)
              (let lp ((i 0) (n-ph 0))
                (if (fx>= i len)
                  #t
                  (let ((c (char->integer (string-ref pat i))))
                    (cond
                      ((or (fx< c #x20) (fx>= c #x7F)) #f)
                      ((or (fx= c 47) (fx= c 92)) #f) ;; '/' or '\'
                      ((and (fx= c 46) (fx< (fx+ i 1) len) (char=? (string-ref pat (fx+ i 1)) #\.)) #f)
                      ((fx= c 37) ;; '%'
                       (if (and (fx< (fx+ i 1) len)
                                (char=? (string-ref pat (fx+ i 1)) #\u)
                                (fx< n-ph max-ph))
                         (lp (fx+ i 2) (fx+ n-ph 1))
                         #f))
                      (else (lp (fx+ i 1) n-ph))))))))))

(def (wbt-format2 pat idx0 idx1)
  (and (string? pat)
       (let ((len (string-length pat)))
         (and (> len 0)
              (< len +wbt-pat-max+)
              (let lp ((i 0) (which 0) (chunks '()))
                (if (fx>= i len)
                  (apply string-append (reverse chunks))
                  (let ((ch (string-ref pat i)))
                    (if (char=? ch #\%)
                      (if (and (fx< (fx+ i 1) len)
                               (char=? (string-ref pat (fx+ i 1)) #\u)
                               (fx< which 2))
                        (lp (fx+ i 2)
                            (fx+ which 1)
                            (cons (number->string (if (fx= which 0) idx0 idx1)) chunks))
                        #f)
                      (lp (fx+ i 1) which (cons (string ch) chunks))))))))))

(def (wbt-digest-fnv64 tbl)
  (if (or (not tbl) (> (wbt-table-entry-count tbl) +wbt-max-entries+))
    0
    (let* ((h +fnv64-offset+)
           (h (fnv64-mix-u32-le h (wbt-table-magic tbl)))
           (h (fnv64-mix-u32-le h (wbt-table-version tbl)))
           (h (fnv64-mix-u32-le h (wbt-table-entry-count tbl)))
           (h (fnv64-mix-u32-le h (wbt-table-meta-flags tbl)))
           (ents (wbt-table-entries tbl))
           (n    (wbt-table-entry-count tbl)))
      (let lp ((i 0) (acc h))
        (if (fx>= i n)
          (if (= acc 0) 1 acc)
          (let* ((e (vector-ref ents i))
                 (a (fnv64-mix-u16-le acc (wbt-entry-role-id e)))
                 (a (fnv64-mix-u8     a   (wbt-entry-layer-filter e)))
                 (a (fnv64-mix-u8     a   (wbt-entry-transform-id e)))
                 (a (fnv64-mix-u8     a   (wbt-entry-flags e)))
                 (a (fnv64-mix-cstr-bounded a  (wbt-entry-gguf-pat e) +wbt-pat-max+))
                 (a (fnv64-mix-cstr-bounded a  (wbt-entry-st-pat e)   +wbt-pat-max+)))
            (lp (fx+ i 1) a)))))))

(def (wbt-validate? tbl)
  (and tbl
       (fx= (wbt-table-magic tbl) +wbt-magic+)
       (fx= (wbt-table-version tbl) +wbt-version+)
       (let ((n (wbt-table-entry-count tbl))
             (d (wbt-table-digest-fnv64 tbl)))
         (and (> n 0)
              (<= n +wbt-max-entries+)
              (> d 0)
              (= (wbt-digest-fnv64 tbl) d)
              (let ((ents (wbt-table-entries tbl)))
                (let lp ((i 0))
                  (if (fx>= i n)
                    #t
                    (let* ((e   (vector-ref ents i))
                           (rid (wbt-entry-role-id e))
                           (lf  (wbt-entry-layer-filter e))
                           (tid (wbt-entry-transform-id e))
                           (gp  (wbt-entry-gguf-pat e))
                           (sp  (wbt-entry-st-pat e))
                           (mph (if (fx= lf 0) 0 (if (fx= tid 6) 2 1))))
                      (and (fx>= rid 0) (fx< rid +wrole-count+)
                           (fx>= lf 0) (fx< lf +wfilter-count+)
                           (fx>= tid 0) (fx< tid +wtrans-count+)
                           (wbt-pattern-safe? gp mph)
                           (wbt-pattern-safe? sp mph)
                           (or (> (string-length gp) 0) (> (string-length sp) 0))
                           (lp (fx+ i 1)))))))))))

(def (wbt-entry-matches-layer? filter layer-mask)
  (case filter
    ((0) (not (fx= (bitwise-and layer-mask 1) 0)))
    ((1) (not (fx= (bitwise-and layer-mask 14) 0)))
    ((2) (not (fx= (bitwise-and layer-mask 2) 0)))
    ((3) (not (fx= (bitwise-and layer-mask 4) 0)))
    ((4) (not (fx= (bitwise-and layer-mask 8) 0)))
    ((5) (not (fx= (bitwise-and layer-mask 16) 0)))
    ((6) (not (fx= (bitwise-and layer-mask 32) 0)))
    (else #f)))

(def (%unpack-wbt-entries buf entry-count)
  (let ((ents (make-vector entry-count #f)))
    (let lp ((i 0))
      (when (fx< i entry-count)
        (let ((base (fx* i +wbt-wire-size+)))
          (vector-set! ents i
            (make-wbt-entry
              (u8-ref-u16-le buf base)
              (u8vector-ref buf (fx+ base 2))
              (u8vector-ref buf (fx+ base 3))
              (u8vector-ref buf (fx+ base 4))
              (u8-read-cstr buf (fx+ base 8) (fx- +wbt-pat-max+ 1))
              (u8-read-cstr buf (fx+ base 8 +wbt-pat-max+) (fx- +wbt-pat-max+ 1))))
          (lp (fx+ i 1)))))
    ents))

(def %default-wbt
  (let* ((cnt  (length +universal-default-weight-bindings+))
         (buf  (pack-weight-binding-entries-u8 +universal-default-weight-bindings+))
         (ents (%unpack-wbt-entries buf cnt))
         (dig  (weight-binding-entries-digest-fnv64 +universal-default-weight-bindings+ 0)))
    (make-wbt-table +wbt-magic+ +wbt-version+ cnt 0 0 dig ents)))

(def *wbt-mu*       (make-mutex 'wbt))
(def *active-wbt-b* (make-atomic-box #f))

(def (wbt-install-u8! buf buf-len entry-count meta-flags generation expected-digest)
  (if (or (not (u8vector? buf))
          (<= entry-count 0)
          (> entry-count +wbt-max-entries+)
          (< buf-len (* entry-count +wbt-wire-size+))
          (< (u8vector-length buf) (* entry-count +wbt-wire-size+)))
    0
    (let ((ents (%unpack-wbt-entries buf entry-count)))
      (let ((tbl (make-wbt-table +wbt-magic+ +wbt-version+ entry-count
                                 generation meta-flags expected-digest ents)))
        (if (not (wbt-validate? tbl))
          0
          (begin
            (with-owned-mutex-wait *wbt-mu*
              (atomic-box-set! *active-wbt-b* tbl (memory-order release)))
            1))))))

(def (wbt-active-get)
  (or (atomic-box-ref *active-wbt-b* (memory-order acquire))
      %default-wbt))

(def (wbt-active-digest)      (wbt-table-digest-fnv64 (wbt-active-get)))
(def (wbt-active-generation)  (wbt-table-generation   (wbt-active-get)))
(def (wbt-active-entry-count) (wbt-table-entry-count  (wbt-active-get)))
(def (wbt-active-meta-flags)  (wbt-table-meta-flags   (wbt-active-get)))

(def (wbt-reset!)
  (with-owned-mutex-wait *wbt-mu*
    (atomic-box-set! *active-wbt-b* #f (memory-order release)))
  (void))

;; ============================================================================
;; 2. Kernel Dispatch Policy Table (KDT) — Exact Mirror of `profile_dispatch.c`
;; ============================================================================

(def +kdt-magic+     #x4B4B4454)
(def +kdt-version+   1)
(def +kdt-max-rules+ 256)

(defstruct kdt-rule (op-kind weight-dtype regime audit-0ulp-ok min-b max-b min-n max-n sram-bytes kernel-slot-id) transparent: #t)
(defstruct kdt-table (magic version rule-count max-sram-bytes generation require-0ulp digest-fnv64 rules) transparent: #t)

(def (kdt-digest-fnv64 tbl)
  (if (or (not tbl) (<= (kdt-table-rule-count tbl) 0) (> (kdt-table-rule-count tbl) +kdt-max-rules+))
    0
    (let* ((h +fnv64-offset+)
           (h (fnv64-mix-u32 h (kdt-table-magic tbl)))
           (h (fnv64-mix-u32 h (kdt-table-version tbl)))
           (h (fnv64-mix-u32 h (kdt-table-rule-count tbl)))
           (h (fnv64-mix-u32 h (kdt-table-max-sram-bytes tbl)))
           (h (fnv64-mix-u32 h (kdt-table-require-0ulp tbl)))
           (rs (kdt-table-rules tbl))
           (n  (kdt-table-rule-count tbl)))
      (let lp ((i 0) (acc h))
        (if (fx>= i n)
          (if (= acc 0) 1 acc)
          (let* ((r  (vector-ref rs i))
                 (w0 (bitwise-ior (kdt-rule-op-kind r) (arithmetic-shift (kdt-rule-weight-dtype r) 16)))
                 (w1 (bitwise-ior (kdt-rule-regime r)  (arithmetic-shift (if (not (fx= (kdt-rule-audit-0ulp-ok r) 0)) 1 0) 8)))
                 (a  (fnv64-mix-u32 acc w0))
                 (a  (fnv64-mix-u32 a   w1))
                 (a  (fnv64-mix-u32 a   (kdt-rule-min-b r)))
                 (a  (fnv64-mix-u32 a   (kdt-rule-max-b r)))
                 (a  (fnv64-mix-u32 a   (kdt-rule-min-n r)))
                 (a  (fnv64-mix-u32 a   (kdt-rule-max-n r)))
                 (a  (fnv64-mix-u32 a   (kdt-rule-sram-bytes r)))
                 (a  (fnv64-mix-u32 a   (kdt-rule-kernel-slot-id r))))
            (lp (fx+ i 1) a)))))))

(def (kdt-validate? tbl req0)
  (and tbl
       (fx= (kdt-table-magic tbl) +kdt-magic+)
       (fx= (kdt-table-version tbl) +kdt-version+)
       (let ((n (kdt-table-rule-count tbl))
             (d (kdt-table-digest-fnv64 tbl)))
         (and (> n 0)
              (<= n +kdt-max-rules+)
              (> (kdt-table-max-sram-bytes tbl) 0)
              (or (fx= req0 0) (not (fx= (kdt-table-require-0ulp tbl) 0)))
              (> d 0)
              (= d (kdt-digest-fnv64 tbl))
              (let ((rs (kdt-table-rules tbl)))
                (let lp ((i 0))
                  (if (fx>= i n)
                    #t
                    (let ((r (vector-ref rs i)))
                      (and (>= (kdt-rule-op-kind r) 0) (<= (kdt-rule-op-kind r) 8)
                           (>= (kdt-rule-weight-dtype r) 0) (<= (kdt-rule-weight-dtype r) 5)
                           (>= (kdt-rule-regime r) 0) (<= (kdt-rule-regime r) 2)
                           (>= (kdt-rule-kernel-slot-id r) 0)
                           (> (kdt-rule-min-b r) 0)
                           (<= (kdt-rule-min-b r) (kdt-rule-max-b r))
                           (> (kdt-rule-min-n r) 0)
                           (<= (kdt-rule-min-n r) (kdt-rule-max-n r))
                           (> (kdt-rule-sram-bytes r) 0)
                           (lp (fx+ i 1)))))))))))

(def (kdt-select tbl op-kind weight-dtype regime B N req0 fallback-slot)
  (if (or (not tbl) (<= (kdt-table-rule-count tbl) 0))
    fallback-slot
    (let ((enforce0 (or (not (fx= req0 0)) (not (fx= (kdt-table-require-0ulp tbl) 0))))
          (max-sram (kdt-table-max-sram-bytes tbl))
          (rs       (kdt-table-rules tbl))
          (n        (kdt-table-rule-count tbl)))
      (let lp ((i 0))
        (if (fx>= i n)
          fallback-slot
          (let ((r (vector-ref rs i)))
            (if (and (or (fx= (kdt-rule-op-kind r) 0) (fx= (kdt-rule-op-kind r) op-kind))
                     (or (fx= (kdt-rule-weight-dtype r) 0) (fx= (kdt-rule-weight-dtype r) weight-dtype))
                     (or (fx= (kdt-rule-regime r) 0) (fx= (kdt-rule-regime r) regime))
                     (>= B (kdt-rule-min-b r)) (<= B (kdt-rule-max-b r))
                     (>= N (kdt-rule-min-n r)) (<= N (kdt-rule-max-n r))
                     (> (kdt-rule-sram-bytes r) 0) (<= (kdt-rule-sram-bytes r) max-sram)
                     (or (not enforce0) (not (fx= (kdt-rule-audit-0ulp-ok r) 0))))
              (kdt-rule-kernel-slot-id r)
              (lp (fx+ i 1)))))))))

(def *kdt-mu*       (make-mutex 'kdt))
(def *active-kdt-b* (make-atomic-box #f))

(def (kdt-install-u32! words rule-count max-sram req0 gen expected-digest)
  (if (or (not (u32vector? words))
          (<= rule-count 0)
          (> rule-count +kdt-max-rules+)
          (<= max-sram 0)
          (< (u32vector-length words) (* rule-count 8)))
    0
    (let ((rs (make-vector rule-count #f))
          (r0 (if (fx= req0 0) 0 1)))
      (let lp ((i 0))
        (when (fx< i rule-count)
          (let* ((o  (fx* i 8))
                 (w0 (u32vector-ref words o))
                 (w1 (u32vector-ref words (fx+ o 1))))
            (vector-set! rs i
              (make-kdt-rule
                (bitwise-and w0 #xFFFF)
                (bitwise-and (arithmetic-shift w0 -16) #xFFFF)
                (bitwise-and w1 #xFF)
                (if (fx= (bitwise-and (arithmetic-shift w1 -8) #xFF) 0) 0 1)
                (u32vector-ref words (fx+ o 2))
                (u32vector-ref words (fx+ o 3))
                (u32vector-ref words (fx+ o 4))
                (u32vector-ref words (fx+ o 5))
                (u32vector-ref words (fx+ o 6))
                (u32vector-ref words (fx+ o 7))))
            (lp (fx+ i 1)))))
      (let ((tbl (make-kdt-table +kdt-magic+ +kdt-version+ rule-count max-sram gen r0 expected-digest rs)))
        (if (not (kdt-validate? tbl r0))
          0
          (begin
            (with-owned-mutex-wait *kdt-mu*
              (atomic-box-set! *active-kdt-b* tbl (memory-order release)))
            1))))))

(def (kdt-active-select op-kind weight-dtype regime B N req0 fallback)
  (kdt-select (atomic-box-ref *active-kdt-b* (memory-order acquire))
              op-kind weight-dtype regime B N req0 fallback))

(def (kdt-active-digest)
  (let ((t (atomic-box-ref *active-kdt-b* (memory-order acquire))))
    (if t (kdt-table-digest-fnv64 t) 0)))

(def (kdt-active-generation)
  (let ((t (atomic-box-ref *active-kdt-b* (memory-order acquire))))
    (if t (kdt-table-generation t) 0)))

(def (kdt-active-rule-count)
  (let ((t (atomic-box-ref *active-kdt-b* (memory-order acquire))))
    (if t (kdt-table-rule-count t) 0)))

(def (kdt-reset!)
  (with-owned-mutex-wait *kdt-mu*
    (atomic-box-set! *active-kdt-b* #f (memory-order release)))
  (void))

;; Register `kdt-install-u32!` into `runtime/substrate-bridge/profile-bundle.ss`
;; (strictly acyclic `Runtime.inference-engine -> Runtime.emmu-kv` direction).
(register-profile-bundle-kdt-installer! kdt-install-u32!)

;; ============================================================================
;; 3. Scheme Compute DAG Descriptor — Delegated to `compiler/graph-ir/dag-flags`
;;    & `runtime/substrate-bridge/platform-catalog::dag-desc-compute-digest-fields`
;; ============================================================================

(def +dag-fast-only-mask+ +dag-fast-only-flags-mask+)
(def +dag-known-mask+     +dag-known-flags-mask+)

(defstruct dag-desc
  (digest-fnv64 flags cpu-gqa-min-ops cpu-mla-min-ops cpu-ssm-min-ops
   metal-moe-4sg-min-batch metal-moe-4sg-min-dim metal-moe-rms-min-batch
   metal-fused-swiglu-max-b metal-multi-proj-max-b cuda-graph-max-batch generation)
  transparent: #t)

(def (dag-desc-compute-digest d)
  (if (not d)
    0
    (dag-desc-compute-digest-fields
      (dag-desc-flags d)
      (dag-desc-cpu-gqa-min-ops d)
      (dag-desc-cpu-mla-min-ops d)
      (dag-desc-cpu-ssm-min-ops d)
      (dag-desc-metal-moe-4sg-min-batch d)
      (dag-desc-metal-moe-4sg-min-dim d)
      (dag-desc-metal-moe-rms-min-batch d)
      (dag-desc-metal-fused-swiglu-max-b d)
      (dag-desc-metal-multi-proj-max-b d)
      (dag-desc-cuda-graph-max-batch d))))

(def (dag-desc-default req0)
  (let* ((fl (bitwise-ior +dag-default-flags+ (if (not (fx= req0 0)) +dag-require-0ulp+ +dag-fast-only-mask+)))
         (d  (make-dag-desc 0 fl 786432 786432 786432 16 512 8 16 48 32 0)))
    (set! (dag-desc-digest-fnv64 d) (dag-desc-compute-digest d))
    d))

(def (dag-desc-make digest flags cg cm cs m4b m4d mrb swb mpb cgb gen)
  (make-dag-desc digest flags cg cm cs m4b m4d mrb swb mpb cgb gen))

(def (dag-desc-validate? d req0)
  (and d
       (let ((fl (dag-desc-flags d)))
         (and (= (bitwise-and fl (bitwise-not +dag-known-mask+)) 0)
              (or (fx= req0 0) (not (= (bitwise-and fl +dag-require-0ulp+) 0)))
              (or (and (fx= req0 0) (= (bitwise-and fl +dag-require-0ulp+) 0))
                  (= (bitwise-and fl +dag-fast-only-mask+) 0))
              (>= (dag-desc-cpu-gqa-min-ops d) 0)
              (<= (dag-desc-cpu-gqa-min-ops d) 67108864)
              (>= (dag-desc-cpu-mla-min-ops d) 0)
              (<= (dag-desc-cpu-mla-min-ops d) 67108864)
              (>= (dag-desc-cpu-ssm-min-ops d) 0)
              (<= (dag-desc-cpu-ssm-min-ops d) 67108864)
              (>  (dag-desc-metal-moe-4sg-min-batch d) 0)
              (<= (dag-desc-metal-moe-4sg-min-batch d) 256)
              (>= (dag-desc-metal-moe-4sg-min-dim d) 0)
              (<= (dag-desc-metal-moe-4sg-min-dim d) 16384)
              (>  (dag-desc-metal-moe-rms-min-batch d) 0)
              (<= (dag-desc-metal-moe-rms-min-batch d) 256)
              (>= (dag-desc-metal-fused-swiglu-max-b d) 0)
              (<= (dag-desc-metal-fused-swiglu-max-b d) (platform-max-batch-cap))
              (>= (dag-desc-metal-multi-proj-max-b d) 0)
              (<= (dag-desc-metal-multi-proj-max-b d) (platform-max-batch-cap))
              (>= (dag-desc-cuda-graph-max-batch d) 0)
              (<= (dag-desc-cuda-graph-max-batch d) (platform-max-batch-cap))
              (>  (dag-desc-digest-fnv64 d) 0)
              (=  (dag-desc-digest-fnv64 d) (dag-desc-compute-digest d))))))

;; ============================================================================
;; 4. Unbounded Scheme Plan Bytecode — Exact Mirror of `plan_bytecode.c`
;; ============================================================================

(def +plan-magic+          #x4B504C4E)
(def +plan-version+        1)
(def +plan-max-ops+        4096)
(def +plan-layer-per-iter+ #xFFFF)
(def +plan-op-count+       32)
(def +scratch-count+       11)
(def +scratch-none+        255)

(defstruct plan-op (opcode src-a src-b dst flags layer-idx param0 param1) transparent: #t)
(defstruct plan-program
  (magic version op-count n-layers regime generation require-0ulp scheme-owned
   unrolled-layers ext-provider-ops fused-saved-ops digest-fnv64 ops)
  transparent: #t)

(def (%scratch-valid? s allow-none?)
  (if (fx= s +scratch-none+) allow-none? (fx< s +scratch-count+)))

(def (plan-program-compute-digest prog)
  (if (or (not prog) (<= (plan-program-op-count prog) 0) (> (plan-program-op-count prog) +plan-max-ops+))
    0
    (let* ((h +fnv64-offset+)
           (h (fnv64-mix-u32 h (plan-program-magic prog)))
           (h (fnv64-mix-u32 h (plan-program-version prog)))
           (h (fnv64-mix-u32 h (plan-program-op-count prog)))
           (h (fnv64-mix-u32 h (plan-program-n-layers prog)))
           (h (fnv64-mix-u32 h (plan-program-regime prog)))
           (h (fnv64-mix-u32 h (bitwise-ior (plan-program-require-0ulp prog)
                                            (arithmetic-shift (plan-program-scheme-owned prog) 8))))
           (ops (plan-program-ops prog))
           (n   (plan-program-op-count prog)))
      (let lp ((i 0) (acc h))
        (if (fx>= i n)
          (if (= acc 0) 1 acc)
          (let* ((op (vector-ref ops i))
                 (w0 (bitwise-ior (plan-op-opcode op)
                                  (arithmetic-shift (plan-op-src-a op) 16)
                                  (arithmetic-shift (plan-op-src-b op) 24)))
                 (w1 (bitwise-ior (plan-op-dst op)
                                  (arithmetic-shift (plan-op-flags op) 8)
                                  (arithmetic-shift (plan-op-layer-idx op) 16)))
                 (a  (fnv64-mix-u32 acc w0))
                 (a  (fnv64-mix-u32 a   w1))
                 (a  (fnv64-mix-u32 a   (plan-op-param0 op)))
                 (a  (fnv64-mix-u32 a   (plan-op-param1 op))))
            (lp (fx+ i 1) a)))))))

(def (plan-program-validate? prog req0)
  (and prog
       (fx= (plan-program-magic prog) +plan-magic+)
       (fx= (plan-program-version prog) +plan-version+)
       (let ((n   (plan-program-op-count prog))
             (nl  (plan-program-n-layers prog))
             (reg (plan-program-regime prog))
             (enf (or (not (fx= req0 0)) (not (fx= (plan-program-require-0ulp prog) 0)))))
         (and (> n 0) (<= n +plan-max-ops+)
              (> nl 0) (>= reg 0) (<= reg 2)
              (or (fx= req0 0) (not (fx= (plan-program-require-0ulp prog) 0)))
              (> (plan-program-digest-fnv64 prog) 0)
              (= (plan-program-digest-fnv64 prog) (plan-program-compute-digest prog))
              (let ((ops (plan-program-ops prog)))
                (let lp ((i 0) (prev-l 0) (saw-u? #f) (saw-p? #f))
                  (if (fx>= i n)
                    #t
                    (let* ((op  (vector-ref ops i))
                           (oc  (plan-op-opcode op))
                           (fl  (plan-op-flags op))
                           (sa  (plan-op-src-a op))
                           (sb  (plan-op-src-b op))
                           (ds  (plan-op-dst op))
                           (li  (plan-op-layer-idx op))
                           (pi? (fx= li +plan-layer-per-iter+))
                           (su2 (or saw-u? (not pi?)))
                           (sp2 (or saw-p? pi?)))
                      (and (fx>= oc 0) (fx< oc +plan-op-count+)
                           (fx= (bitwise-and fl (bitwise-not #x0F)) 0)
                           (%scratch-valid? sa #t)
                           (%scratch-valid? sb #t)
                           (%scratch-valid? ds #f)
                           (or pi? (and (fx>= li 0) (fx< li nl) (or (not saw-u?) (fx>= li prev-l))))
                           (not (and sp2 su2))
                           (or (not enf) (not (fx= (bitwise-and fl 1) 0)))
                           (or (not (fx= (bitwise-and fl 2) 0))
                               (and (or (fx= sa +scratch-none+) (not (fx= ds sa)))
                                    (or (fx= sb +scratch-none+) (not (fx= ds sb)))))
                           (lp (fx+ i 1) (if pi? prev-l li) su2 sp2))))))))))

(def (plan-program-create-from-u32 words op-count n-layers regime gen req0 scheme-owned fused-saved expected-digest)
  (if (or (not (u32vector? words))
          (<= op-count 0) (> op-count +plan-max-ops+)
          (<= n-layers 0)
          (< (u32vector-length words) (* op-count 4)))
    #f
    (let ((ops (make-vector op-count #f))
          (r0  (if (fx= req0 0) 0 1))
          (so  (if (fx= scheme-owned 0) 0 1)))
      (let lp ((i 0) (ext 0) (unr 0))
        (if (fx>= i op-count)
          (let ((prog (make-plan-program +plan-magic+ +plan-version+ op-count n-layers regime
                                         gen r0 so unr ext fused-saved expected-digest ops)))
            (and (plan-program-validate? prog r0) prog))
          (let* ((o  (fx* i 4))
                 (w0 (u32vector-ref words o))
                 (w1 (u32vector-ref words (fx+ o 1)))
                 (w2 (u32vector-ref words (fx+ o 2)))
                 (w3 (u32vector-ref words (fx+ o 3)))
                 (oc (bitwise-and w0 #xFFFF))
                 (sa (bitwise-and (arithmetic-shift w0 -16) #xFF))
                 (sb (bitwise-and (arithmetic-shift w0 -24) #xFF))
                 (ds (bitwise-and w1 #xFF))
                 (fl (bitwise-and (arithmetic-shift w1 -8) #xFF))
                 (li (bitwise-and (arithmetic-shift w1 -16) #xFFFF)))
            (vector-set! ops i (make-plan-op oc sa sb ds fl li w2 w3))
            (lp (fx+ i 1)
                (if (or (fx= oc 18) (fx= oc 19) (not (fx= (bitwise-and fl 8) 0))) (fx+ ext 1) ext)
                (if (not (fx= li +plan-layer-per-iter+)) 1 unr))))))))

;; ============================================================================
;; 5. Linear / Attention Provider Registry Status (Pure Scheme)
;; ============================================================================

(def *mps-ext-registered-b* (make-atomic-fxbox 0))
(def *mps-dispatch-count-b* (make-atomic-fxbox 0))
(def *mps-fallback-count-b* (make-atomic-fxbox 0))

(def (linear-active-provider-name backend dtype-name req0)
  (cond
    ((and (string=? backend "metal")
          (fx= (atomic-fxbox-ref *mps-ext-registered-b* (memory-order acquire)) 1)
          (fx= req0 0)
          (member dtype-name '("f16" "bf16" "f32")))
     "mps-external")
    ((string=? backend "metal") "metal-blind-tape-0ulp")
    (else "scheme-fanout-0ulp")))

(def (linear-active-is-0ulp backend dtype-name req0)
  (if (and (string=? backend "metal")
           (fx= (atomic-fxbox-ref *mps-ext-registered-b* (memory-order acquire)) 1)
           (fx= req0 0)
           (member dtype-name '("f16" "bf16" "f32")))
    0
    1))

(def (linear-mps-register-external!)
  (atomic-fxbox-set! *mps-ext-registered-b* 1 (memory-order release))
  1)

(def (linear-mps-dispatch-count) (atomic-fxbox-ref *mps-dispatch-count-b* (memory-order acquire)))
(def (linear-mps-fallback-count) (atomic-fxbox-ref *mps-fallback-count-b* (memory-order acquire)))

(def (attn-active-provider-name backend state-name req0 head-dim)
  (cond
    ((string=? backend "metal")
     (if (and (fx= req0 0) (string=? state-name "gqa")) "metal-flash-gqa" "metal-blind-0ulp"))
    (else "scheme-fanout-0ulp")))
