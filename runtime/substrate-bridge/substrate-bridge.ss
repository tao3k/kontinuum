;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Substrate Framework Boundary Bridge (`runtime/framework/substrate-bridge.ss`, ADR-0089).
;;;
;;; Layer Rank 1 (strictly above C Substrate Mechanism Framework [0], strictly below
;;; Gerbil-SMP Scheme Dynamic Framework [2] and Server [3]).
;;; Performs fail-closed verification of the C Substrate Mechanism Framework's
;;; 48-byte FNV-64-signed capability manifest (`policy_bits == 0`, closed 4-role mask)
;;; so Scheme dynamically discovers hardware ISA mechanisms without C-side policy.
;;; Strictly ZERO `Any`/`:t` types, ZERO `server/` imports, ZERO `getenv()`.

(import :tao3k/kontinuum/csrc/ffi-platform)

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
        query-substrate-caps
        active-substrate-caps
        substrate-framework-boundary-admissible?)

(def +substrate-fw-magic+         #x4B534657)
(def +substrate-fw-abi-version+   1)
(def +substrate-role-allowed-mask+ #x0F)

(def +cap-arm64-neon+             (arithmetic-shift 1 0))
(def +cap-hw-fp16+                (arithmetic-shift 1 1))
(def +cap-q4-4b32r+               (arithmetic-shift 1 2))
(def +cap-q8-4b4r+                (arithmetic-shift 1 3))
(def +cap-gdn-col16+              (arithmetic-shift 1 4))
(def +cap-gqa-group4+             (arithmetic-shift 1 5))
(def +cap-ngram-neon+             (arithmetic-shift 1 6))
(def +cap-bitset-neon+            (arithmetic-shift 1 7))
(def +cap-plan-bytecode+          (arithmetic-shift 1 8))
(def +cap-lockfree-pool+          (arithmetic-shift 1 9))
(def +cap-arm-sdot+               (arithmetic-shift 1 10))
(def +cap-arm-i8mm+               (arithmetic-shift 1 11))
(def +cap-q4k-i8mm+               (arithmetic-shift 1 12))
(def +cap-fused-glu-i8mm+         (arithmetic-shift 1 13))
(def +cap-q6k-i8mm+               (arithmetic-shift 1 14))
(def +cap-mixed-layer-graph+      (arithmetic-shift 1 15))
(def +cap-rmsnorm-q8-fused+       (arithmetic-shift 1 16))
(def +cap-stream-sparse-lmhead+   (arithmetic-shift 1 17))
(def +cap-gdn-chunked-wy+         (arithmetic-shift 1 18))
(def +cap-gdn-prefix-commit+      (arithmetic-shift 1 19))
(def +cap-emmu-super32-attn+       (arithmetic-shift 1 20))
(def +cap-emmu-strat-gdn-wy+       (arithmetic-shift 1 21))
(def +cap-emmu-batched-super32+    (arithmetic-shift 1 22))
(def +cap-emmu-neon-strat-codec+   (arithmetic-shift 1 23))
(def +cap-emmu-fused-pipeline+     (arithmetic-shift 1 24))
(def +cap-emmu-fp16-kv-2d+         (arithmetic-shift 1 25))
(def +cap-emmu-int8-i8mm-kv+       (arithmetic-shift 1 26))
(def +cap-emmu-mixed-kv-1024x+     (arithmetic-shift 1 27))
(def +cap-emmu-tier-migrate-overlap+ (arithmetic-shift 1 28))
(def +cap-emmu-merkle-hybrid+        (arithmetic-shift 1 29))
(def +cap-emmu-spec-tree-i8mm-gdn+   (arithmetic-shift 1 30))
(def +cap-emmu-metal-async-ffn+      (arithmetic-shift 1 31))

(def +fnv64-offset+ 14695981039346656037)
(def +fnv64-prime+  1099511628211)
(def +u64-mask+     #xFFFFFFFFFFFFFFFF)
(def +u32-mask+     #xFFFFFFFF)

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
  final: #t)

(def (%fnv64-byte (h : :integer) (b : :fixnum)) => :integer
  (bitwise-and (* (bitwise-xor h b) +fnv64-prime+) +u64-mask+))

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
    (let* ((h0 +fnv64-offset+)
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
         (fx>= s.pool-threads 1)
         (fx>= s.k-tile-blks 1)
         (fx>= s.r-panel-rows 1)
         (fx>= s.deltanet-col-tile 1)
         (fx= s.reserved 0)
         (= s.digest (substrate-caps-compute-digest s)))))

(def (substrate-caps-has-isa? (c : substrate-caps) (cap-bit : :fixnum)) => :boolean
  (not (fx= (fxand (substrate-caps-isa-mask c) cap-bit) 0)))

(def (query-substrate-caps) => substrate-caps
  (let* ((buf (make-u64vector 6 0))
         (ok  (c-kont-substrate-framework-caps-u64 buf)))
    (when (not (fx= ok 1))
      (error "C Substrate Mechanism Framework capability probe failed closed" ok))
    (let* ((w0 (u64vector-ref buf 0))
           (w1 (u64vector-ref buf 1))
           (w2 (u64vector-ref buf 2))
           (w3 (u64vector-ref buf 3))
           (w4 (u64vector-ref buf 4))
           (w5 (u64vector-ref buf 5))
           (caps (make-substrate-caps
                   (bitwise-and w0 +u32-mask+)
                   (:- (bitwise-and (arithmetic-shift w0 -32) +u32-mask+) :fixnum)
                   (:- (bitwise-and w1 +u32-mask+) :fixnum)
                   (:- (bitwise-and (arithmetic-shift w1 -32) +u32-mask+) :fixnum)
                   (:- (bitwise-and w2 +u32-mask+) :fixnum)
                   (:- (bitwise-and (arithmetic-shift w2 -32) +u32-mask+) :fixnum)
                   (:- (bitwise-and w3 +u32-mask+) :fixnum)
                   (:- (bitwise-and (arithmetic-shift w3 -32) +u32-mask+) :fixnum)
                   (:- (bitwise-and w4 +u32-mask+) :fixnum)
                   (:- (bitwise-and (arithmetic-shift w4 -32) +u32-mask+) :fixnum)
                   w5)))
      (unless (substrate-caps-valid? caps)
        (error "C Substrate Mechanism Framework capability manifest failed FNV-64 / zero-policy validation"
               (substrate-caps-role-mask caps)
               (substrate-caps-policy-bits caps)))
      caps)))

(def *cached-substrate-caps-mu* (make-mutex 'kont-substrate-caps))
(def *cached-substrate-caps* #f)

(def (active-substrate-caps) => substrate-caps
  (let ((cur *cached-substrate-caps*))
    (if (substrate-caps? cur)
      (:- cur substrate-caps)
      (begin
        (mutex-lock! *cached-substrate-caps-mu*)
        (let ((cur2 *cached-substrate-caps*))
          (if (substrate-caps? cur2)
            (begin (mutex-unlock! *cached-substrate-caps-mu*) (:- cur2 substrate-caps))
            (let ((fresh (query-substrate-caps)))
              (set! *cached-substrate-caps* fresh)
              (mutex-unlock! *cached-substrate-caps-mu*)
              fresh)))))))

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
