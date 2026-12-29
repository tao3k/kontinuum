;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Substrate ISA Capability Port
;;; (`std/contracts/substrate-isa-caps-port-capability.ss`).
;;;
;;; Decouples all `runtime/` control planes (`runtime/emmu-kv/`,
;;; `runtime/residency/`, `runtime/wave-compiler/`) from direct imports of
;;; `runtime/substrate-actuators/substrate-bridge.ss`, eliminating every
;;; non-substrate import of `substrate-bridge` in one shot.
;;;
;;; Single Source of Truth for `substrate-caps` (FNV-64-signed 48-byte
;;; zero-policy capability manifest), all 32 `+cap-*+` ISA flags, and the
;;; wait-free Tier-1 POO slice `substrate.isa-caps-port`
;;; (`SubstrateIsaCapsPortCap.`).
;;;
;;; Dynamic thread-keyed caching ensures `active-substrate-caps` immediately
;;; tracks `with-hermetic-world` processor-count rebinds without stale cache
;;; drift, and allows arbitrary synthetic ISA bitmasks under
;;; `with-substrate-isa-caps-port-capability` or `with-total-hermetic-world`.
;;;
;;; Proven in `dev/proofs/lean/TotalRuntimeHostProbeAndIsaDecouplingSafety.lean`.
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix .call)
        (only-in :clan/poo/type define-type Record)
        "types.ss"
        "capability-mop.ss"
        "host-os-port-capability.ss")

(export +substrate-fw-magic+
        +substrate-fw-abi-version+
        +substrate-role-allowed-mask+
        +cap-arm64-neon+
        +cap-hw-fp16+
        +cap-q4-4b32r+
        +cap-q8-4b4r+
        +cap-gdn-col16+
        +cap-gqa-group4+
        +cap-ngram-neon+
        +cap-bitset-neon+
        +cap-plan-bytecode+
        +cap-lockfree-pool+
        +cap-arm-sdot+
        +cap-arm-i8mm+
        +cap-q4k-i8mm+
        +cap-fused-glu-i8mm+
        +cap-q6k-i8mm+
        +cap-mixed-layer-graph+
        +cap-rmsnorm-q8-fused+
        +cap-stream-sparse-lmhead+
        +cap-gdn-chunked-wy+
        +cap-gdn-prefix-commit+
        +cap-emmu-super32-attn+
        +cap-emmu-strat-gdn-wy+
        +cap-emmu-batched-super32+
        +cap-emmu-neon-strat-codec+
        +cap-emmu-fused-pipeline+
        +cap-emmu-fp16-kv-2d+
        +cap-emmu-int8-i8mm-kv+
        +cap-emmu-mixed-kv-1024x+
        +cap-emmu-tier-migrate-overlap+
        +cap-emmu-merkle-hybrid+
        +cap-emmu-spec-tree-i8mm-gdn+
        +cap-emmu-metal-async-ffn+
        SubstrateIsaCapsPortContract
        SubstrateIsaCapsPortCap.
        make-substrate-isa-caps-port-capability
        make-hermetic-substrate-isa-caps-port
        substrate-isa-caps-port-capability?
        register-substrate-isa-caps-port-capability!
        unregister-substrate-isa-caps-port-capability!
        active-substrate-isa-caps-port-capability
        with-substrate-isa-caps-port-capability
        substrate-caps
        make-substrate-caps
        substrate-caps?
        substrate-caps-magic
        substrate-caps-abi-version
        substrate-caps-role-mask
        substrate-caps-policy-bits
        substrate-caps-isa-mask
        substrate-caps-pool-threads
        substrate-caps-k-tile-blks
        substrate-caps-r-panel-rows
        substrate-caps-deltanet-col-tile
        substrate-caps-digest
        substrate-role-admissible?
        substrate-caps-compute-digest
        substrate-caps-valid?
        substrate-caps-has-isa?
        build-signed-substrate-caps
        query-substrate-caps
        active-substrate-caps
        substrate-has-sdot?
        substrate-has-i8mm?
        substrate-has-q4k-i8mm?
        substrate-has-fused-glu-i8mm?
        substrate-has-q6k-i8mm?
        substrate-has-mixed-layer-graph?
        substrate-has-rmsnorm-q8-fused?
        substrate-has-stream-sparse-lmhead?
        substrate-has-gdn-chunked-wy?
        substrate-has-gdn-prefix-commit?
        substrate-has-emmu-super32-attn?
        substrate-has-emmu-strat-gdn-wy?
        substrate-has-emmu-batched-super32?
        substrate-has-emmu-neon-strat-codec?
        substrate-has-emmu-fused-pipeline?
        substrate-has-emmu-fp16-kv-2d?
        substrate-has-emmu-int8-i8mm-kv?
        substrate-has-emmu-mixed-kv-1024x?
        substrate-has-emmu-tier-migrate-overlap?
        substrate-has-emmu-merkle-hybrid?
        substrate-has-emmu-spec-tree-i8mm-gdn?
        substrate-has-emmu-metal-async-ffn?
        substrate-framework-boundary-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +substrate-fw-magic+         #x4B534657)
(def +substrate-fw-abi-version+   1)
(def +substrate-role-allowed-mask+ #x0F)

(def +cap-arm64-neon+                 (arithmetic-shift 1 0))
(def +cap-hw-fp16+                    (arithmetic-shift 1 1))
(def +cap-q4-4b32r+                   (arithmetic-shift 1 2))
(def +cap-q8-4b4r+                    (arithmetic-shift 1 3))
(def +cap-gdn-col16+                  (arithmetic-shift 1 4))
(def +cap-gqa-group4+                 (arithmetic-shift 1 5))
(def +cap-ngram-neon+                 (arithmetic-shift 1 6))
(def +cap-bitset-neon+                (arithmetic-shift 1 7))
(def +cap-plan-bytecode+              (arithmetic-shift 1 8))
(def +cap-lockfree-pool+              (arithmetic-shift 1 9))
(def +cap-arm-sdot+                   (arithmetic-shift 1 10))
(def +cap-arm-i8mm+                   (arithmetic-shift 1 11))
(def +cap-q4k-i8mm+                   (arithmetic-shift 1 12))
(def +cap-fused-glu-i8mm+             (arithmetic-shift 1 13))
(def +cap-q6k-i8mm+                   (arithmetic-shift 1 14))
(def +cap-mixed-layer-graph+          (arithmetic-shift 1 15))
(def +cap-rmsnorm-q8-fused+           (arithmetic-shift 1 16))
(def +cap-stream-sparse-lmhead+       (arithmetic-shift 1 17))
(def +cap-gdn-chunked-wy+             (arithmetic-shift 1 18))
(def +cap-gdn-prefix-commit+          (arithmetic-shift 1 19))
(def +cap-emmu-super32-attn+          (arithmetic-shift 1 20))
(def +cap-emmu-strat-gdn-wy+          (arithmetic-shift 1 21))
(def +cap-emmu-batched-super32+       (arithmetic-shift 1 22))
(def +cap-emmu-neon-strat-codec+      (arithmetic-shift 1 23))
(def +cap-emmu-fused-pipeline+        (arithmetic-shift 1 24))
(def +cap-emmu-fp16-kv-2d+            (arithmetic-shift 1 25))
(def +cap-emmu-int8-i8mm-kv+          (arithmetic-shift 1 26))
(def +cap-emmu-mixed-kv-1024x+        (arithmetic-shift 1 27))
(def +cap-emmu-tier-migrate-overlap+  (arithmetic-shift 1 28))
(def +cap-emmu-merkle-hybrid+         (arithmetic-shift 1 29))
(def +cap-emmu-spec-tree-i8mm-gdn+    (arithmetic-shift 1 30))
(def +cap-emmu-metal-async-ffn+       (arithmetic-shift 1 31))

(defstruct substrate-caps
  ((magic             : :integer)
   (abi-version       : :fixnum)
   (role-mask         : :fixnum)
   (policy-bits       : :fixnum)
   (isa-mask          : :fixnum)
   (pool-threads      : :fixnum)
   (k-tile-blks       : :fixnum)
   (r-panel-rows      : :fixnum)
   (deltanet-col-tile : :fixnum)
   (reserved          : :fixnum)
   (digest            : :integer))
  id: tao3k/kontinuum#substrate-caps
  final: #t)

(def +%isa-fnv64-offset+ #xCBF29CE484222325)
(def +%isa-fnv64-prime+  #x100000001B3)
(def +%isa-u64-mask+     #xFFFFFFFFFFFFFFFF)
(def +%isa-u32-max+      #xFFFFFFFF)

(def (%fnv64-byte (h : :integer) (b : :fixnum)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and b #xFF)) +%isa-fnv64-prime+)
               +%isa-u64-mask+))

(def (%fnv64-u32 (h : :integer) (v : :integer)) => :integer
  (let* ((h1 (%fnv64-byte h  (bitwise-and v #xFF)))
         (h2 (%fnv64-byte h1 (bitwise-and (arithmetic-shift v -8) #xFF)))
         (h3 (%fnv64-byte h2 (bitwise-and (arithmetic-shift v -16) #xFF))))
    (%fnv64-byte h3 (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (substrate-role-admissible? (role-mask : :fixnum) (policy-bits : :fixnum)) => :boolean
  (and (fx>= role-mask 1)
       (fx<= role-mask +substrate-role-allowed-mask+)
       (fx= policy-bits 0)))

(def (substrate-caps-compute-digest (c : substrate-caps)) => :integer
  (using (s c :- substrate-caps)
    (let* ((h0 +%isa-fnv64-offset+)
           (h1 (%fnv64-u32 h0 s.magic))
           (h2 (%fnv64-u32 h1 s.abi-version))
           (h3 (%fnv64-u32 h2 s.role-mask))
           (h4 (%fnv64-u32 h3 s.policy-bits))
           (h5 (%fnv64-u32 h4 s.isa-mask))
           (h6 (%fnv64-u32 h5 s.pool-threads))
           (h7 (%fnv64-u32 h6 s.k-tile-blks))
           (h8 (%fnv64-u32 h7 s.r-panel-rows))
           (h9 (%fnv64-u32 h8 s.deltanet-col-tile))
           (h10 (%fnv64-u32 h9 s.reserved)))
      (if (= h10 0) 1 h10))))

(def (substrate-caps-valid? (c : substrate-caps)) => :boolean
  (using (s c :- substrate-caps)
    (and (= s.magic +substrate-fw-magic+)
         (fx= s.abi-version +substrate-fw-abi-version+)
         (substrate-role-admissible? s.role-mask s.policy-bits)
         (fx>= s.isa-mask 0)
         (fx<= s.isa-mask +%isa-u32-max+)
         (fx>= s.pool-threads 1)
         (fx<= s.pool-threads +%isa-u32-max+)
         (fx>= s.k-tile-blks 1)
         (fx<= s.k-tile-blks +%isa-u32-max+)
         (fx>= s.r-panel-rows 1)
         (fx<= s.r-panel-rows +%isa-u32-max+)
         (fx>= s.deltanet-col-tile 1)
         (fx<= s.deltanet-col-tile +%isa-u32-max+)
         (fx= s.reserved 0)
         (= s.digest (substrate-caps-compute-digest s)))))

(def (substrate-caps-has-isa? (c : substrate-caps) (cap-bit : :fixnum)) => :boolean
  (and (substrate-caps-valid? c)
       (fx> cap-bit 0)
       (fx<= cap-bit +%isa-u32-max+)
       (fx= (fxand (substrate-caps-isa-mask c) cap-bit) cap-bit)))

(def (build-signed-substrate-caps
       isa-mask:          (imask : :fixnum := #xFFFFFFFF)
       pool-threads:      (pthr  : :fixnum := 1)
       k-tile-blks:       (ktb   : :fixnum := 4)
       r-panel-rows:      (rpr   : :fixnum := 4)
       deltanet-col-tile: (dct   : :fixnum := 16)
       role-mask:         (rmask : :fixnum := +substrate-role-allowed-mask+)
       policy-bits:       (pbits : :fixnum := 0)) => substrate-caps
  (let* ((threads (fxmax 1 pthr))
         (raw (make-substrate-caps
                +substrate-fw-magic+
                +substrate-fw-abi-version+
                rmask pbits imask threads ktb rpr dct 0 0))
         (dg  (substrate-caps-compute-digest raw))
         (caps (make-substrate-caps
                 +substrate-fw-magic+
                 +substrate-fw-abi-version+
                 rmask pbits imask threads ktb rpr dct 0 dg)))
    (unless (substrate-caps-valid? caps)
      (error "Substrate capability manifest failed FNV-64 / zero-policy validation"
             (substrate-caps-role-mask caps)
             (substrate-caps-policy-bits caps)))
    caps))

(define-type SubstrateIsaCapsPortContract
  (.mix (Record query-caps:  [ProcedureType]
                active-caps: [ProcedureType])
        CapabilitySliceContract))

(.def (SubstrateIsaCapsPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-isa-caps-port-capability
  slice-name:   'substrate.isa-caps-port
  .contract:    SubstrateIsaCapsPortContract)

(def (make-substrate-isa-caps-port-capability
       (id : :symbol)
       %query-caps
       %active-caps)
  (let ((cap (.mix (.o provider-id: id
                       registered?: #t
                       query-caps:  %query-caps
                       active-caps: %active-caps)
                   SubstrateIsaCapsPortCap.)))
    (.call cap .validate!)
    cap))

;; 100% pure-Scheme hermetic ISA capability port provider.
;; When `pool-threads:` is `#f`, dynamically tracks `(host-os-port-processor-count)`
;; with a thread-keyed atomic cache `(cons threads caps)` so changing hermetic
;; CPU counts never suffers stale-cache drift.
(def (make-hermetic-substrate-isa-caps-port
       (id : :symbol := 'hermetic-substrate-isa-caps-port)
       isa-mask:          (%isa-mask #xFFFFFFFF)
       pool-threads:      (%pool-threads #f)
       k-tile-blks:       (%k-tile-blks 4)
       r-panel-rows:      (%r-panel-rows 4)
       deltanet-col-tile: (%deltanet-col-tile 16)
       role-mask:         (%role-mask +substrate-role-allowed-mask+)
       policy-bits:       (%policy-bits 0))
  (when (and %pool-threads
             (or (not (fixnum? %pool-threads))
                 (fx< %pool-threads 1)
                 (fx> %pool-threads +%isa-u32-max+)))
    (error "make-hermetic-substrate-isa-caps-port: invalid pool-threads" %pool-threads))
  (let ((cache-box (make-atomic-box #f)))
    (def (resolve-threads) => :fixnum
      (if (fixnum? %pool-threads)
        (fxmax 1 %pool-threads)
        (fxmax 1 (host-os-port-processor-count))))
    (def (do-query) => substrate-caps
      (build-signed-substrate-caps
        isa-mask:          %isa-mask
        pool-threads:      (resolve-threads)
        k-tile-blks:       %k-tile-blks
        r-panel-rows:      %r-panel-rows
        deltanet-col-tile: %deltanet-col-tile
        role-mask:         %role-mask
        policy-bits:       %policy-bits))
    (def (do-active) => substrate-caps
      (let* ((thr (resolve-threads))
             (cur (atomic-box-ref cache-box (memory-order acquire))))
        (if (and (pair? cur) (fx= (car cur) thr) (substrate-caps? (cdr cur)))
          (:- (cdr cur) substrate-caps)
          (let* ((fresh (do-query))
                 (entry (cons thr fresh))
                 (prev  (atomic-box-compare-and-swap! cache-box cur entry (memory-order acquire-release))))
            (if (and (pair? prev) (fx= (car prev) thr) (substrate-caps? (cdr prev)))
              (:- (cdr prev) substrate-caps)
              fresh)))))
    ;; Fail closed eagerly if manifest geometry, ISA mask, or zero-policy contract is invalid.
    (do-query)
    (make-substrate-isa-caps-port-capability id do-query do-active)))

(def %default-hermetic-substrate-isa-caps-port
  (make-hermetic-substrate-isa-caps-port 'default-hermetic-substrate-isa-caps-port))

(def (substrate-isa-caps-port-capability? x) => :boolean
  (capability-slice-instance? x SubstrateIsaCapsPortCap.))

(def (register-substrate-isa-caps-port-capability! cap)
  (unless (substrate-isa-caps-port-capability? cap)
    (error "register-substrate-isa-caps-port-capability!: expected SubstrateIsaCapsPortCap." cap))
  (register-capability-slice! 'substrate.isa-caps-port cap))

(def (unregister-substrate-isa-caps-port-capability!)
  (unregister-capability-slice! 'substrate.isa-caps-port))

(def (active-substrate-isa-caps-port-capability)
  (or (active-capability-slice 'substrate.isa-caps-port)
      %default-hermetic-substrate-isa-caps-port))

(def (with-substrate-isa-caps-port-capability cap thunk)
  (unless (substrate-isa-caps-port-capability? cap)
    (error "with-substrate-isa-caps-port-capability: expected SubstrateIsaCapsPortCap." cap))
  (with-capability-slice 'substrate.isa-caps-port cap thunk))

;;; =========================================================================
;;; Public Tier-1 Substrate ISA Capability Facade
;;; =========================================================================

(def (%ensure-valid-substrate-caps caps (site : :symbol)) => substrate-caps
  (unless (and (substrate-caps? caps) (substrate-caps-valid? caps))
    (error "Substrate ISA capability port returned invalid or tampered manifest" site caps))
  (:- caps substrate-caps))

(def (query-substrate-caps) => substrate-caps
  (%ensure-valid-substrate-caps
    ((.@ (active-substrate-isa-caps-port-capability) query-caps))
    'query-substrate-caps))

(def (active-substrate-caps) => substrate-caps
  (%ensure-valid-substrate-caps
    ((.@ (active-substrate-isa-caps-port-capability) active-caps))
    'active-substrate-caps))

(def (substrate-has-sdot?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-arm-sdot+))

(def (substrate-has-i8mm?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-arm-i8mm+))

(def (substrate-has-q4k-i8mm?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-q4k-i8mm+))

(def (substrate-has-fused-glu-i8mm?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-fused-glu-i8mm+))

(def (substrate-has-q6k-i8mm?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-q6k-i8mm+))

(def (substrate-has-mixed-layer-graph?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-mixed-layer-graph+))

(def (substrate-has-rmsnorm-q8-fused?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-rmsnorm-q8-fused+))

(def (substrate-has-stream-sparse-lmhead?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-stream-sparse-lmhead+))

(def (substrate-has-gdn-chunked-wy?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-gdn-chunked-wy+))

(def (substrate-has-gdn-prefix-commit?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-gdn-prefix-commit+))

(def (substrate-has-emmu-super32-attn?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-super32-attn+))

(def (substrate-has-emmu-strat-gdn-wy?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-strat-gdn-wy+))

(def (substrate-has-emmu-batched-super32?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-batched-super32+))

(def (substrate-has-emmu-neon-strat-codec?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-neon-strat-codec+))

(def (substrate-has-emmu-fused-pipeline?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-fused-pipeline+))

(def (substrate-has-emmu-fp16-kv-2d?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-fp16-kv-2d+))

(def (substrate-has-emmu-int8-i8mm-kv?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-int8-i8mm-kv+))

(def (substrate-has-emmu-mixed-kv-1024x?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-mixed-kv-1024x+))

(def (substrate-has-emmu-tier-migrate-overlap?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-tier-migrate-overlap+))

(def (substrate-has-emmu-merkle-hybrid?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-merkle-hybrid+))

(def (substrate-has-emmu-spec-tree-i8mm-gdn?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-spec-tree-i8mm-gdn+))

(def (substrate-has-emmu-metal-async-ffn?) => :boolean
  (substrate-caps-has-isa? (active-substrate-caps) +cap-emmu-metal-async-ffn+))

(def (substrate-framework-boundary-admissible?) => :boolean
  (let ((caps (active-substrate-caps)))
    (and (substrate-caps-valid? caps)
         (fx= (substrate-caps-policy-bits caps) 0)
         (substrate-caps-has-isa? caps +cap-plan-bytecode+))))

(for-each materialize-capability-slice! (list SubstrateIsaCapsPortCap. %default-hermetic-substrate-isa-caps-port))
