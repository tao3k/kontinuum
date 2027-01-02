;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Host Silicon Topology, Mach QoS Lane Affinity & Proof-Carrying
;;; `Byte-DFA x H19` Draft Compaction (`runtime/residency/features/silicon-concurrency/topology.ss`,
;;; Levers M1 / M2-H21 / M3a, backed by `csrc/include/platform/`).
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane`).
;;; Grounded in `SingleHostSiliconConcurrencyAndCascadeSafety.lean` (10/10)
;;; and CBMC `silicon-concurrency-and-cascade-c11/harness.c` (0/127, 8/8 mutants).

(import :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane)

(export silicon-topology
        silicon-topology?
        probe-silicon-topology
        silicon-topology->alist
        silicon-choose-workers
        silicon-align-cacheline
        silicon-align-vm-page
        silicon-pin-hot-p-core!
        silicon-pin-bg-e-core!
        silicon-pin-all-async!
        h21-compact-draft-wave
        h21-verify-compacted-wave)

(defstruct silicon-topology
  ((platform          : :string)
   (raw-u64           : :t)
   (total-cores       : :fixnum)
   (p-cores           : :fixnum)
   (e-cores           : :fixnum)
   (p-cpus-per-l2     : :fixnum)
   (e-cpus-per-l2     : :fixnum)
   (cacheline-bytes   : :fixnum)
   (page-bytes        : :fixnum)
   (p-l2-bytes        : :t)
   (e-l2-bytes        : :t)
   (p-l1d-bytes       : :t)
   (e-l1d-bytes       : :t)
   (unified-mem-bytes : :t))
  final: #t)

(def (probe-silicon-topology) => silicon-topology
  (let ((v (silicon-probe-topo-u64)))
    (make-silicon-topology
      (platform-name) v
      (:- (u64vector-ref v 0) :fixnum)
      (:- (u64vector-ref v 1) :fixnum)
      (:- (u64vector-ref v 2) :fixnum)
      (:- (u64vector-ref v 3) :fixnum)
      (:- (u64vector-ref v 4) :fixnum)
      (:- (u64vector-ref v 5) :fixnum)
      (:- (u64vector-ref v 6) :fixnum)
      (u64vector-ref v 7)
      (u64vector-ref v 8)
      (u64vector-ref v 9)
      (u64vector-ref v 10)
      (u64vector-ref v 11))))

(def (silicon-topology->alist (t : silicon-topology)) => :list
  `((platform . ,t.platform)
    (total-cores . ,t.total-cores)
    (p-cores . ,t.p-cores)
    (e-cores . ,t.e-cores)
    (p-cpus-per-l2 . ,t.p-cpus-per-l2)
    (e-cpus-per-l2 . ,t.e-cpus-per-l2)
    (cacheline-bytes . ,t.cacheline-bytes)
    (page-bytes . ,t.page-bytes)
    (p-l2-bytes . ,t.p-l2-bytes)
    (e-l2-bytes . ,t.e-l2-bytes)
    (p-l1d-bytes . ,t.p-l1d-bytes)
    (e-l1d-bytes . ,t.e-l1d-bytes)
    (unified-mem-bytes . ,t.unified-mem-bytes)))

(def (silicon-choose-workers (t : silicon-topology) lane-sym (want-tasks : :fixnum)
                             (working-bytes 0)) => :fixnum
  (let ((lk (cond
              ((eq? lane-sym 'hot-p-core) +lane-hot-p-core+)
              ((eq? lane-sym 'bg-e-core)  +lane-bg-e-core+)
              ((eq? lane-sym 'all-async)  +lane-all-async+)
              (else (error "unknown silicon lane" lane-sym)))))
    (silicon-choose-lane-workers-u64 t.raw-u64 lk want-tasks working-bytes)))

(def (silicon-align-cacheline (t : silicon-topology) n)
  (silicon-align-up n t.cacheline-bytes))

(def (silicon-align-vm-page (t : silicon-topology) n)
  (silicon-align-up n t.page-bytes))

(def (silicon-pin-hot-p-core!) => :boolean
  (silicon-apply-lane-qos! +lane-hot-p-core+))

(def (silicon-pin-bg-e-core!) => :boolean
  (silicon-apply-lane-qos! +lane-bg-e-core+))

(def (silicon-pin-all-async!) => :boolean
  (silicon-apply-lane-qos! +lane-all-async+))

;; M2 (H21): Fuse contiguous `|legal| == 1` Byte-DFA forced spans + `H19`
;; memo-tree grafted continuation tokens inside a single `W <= 63` wave.
;; Optional `out-wave` (`u32vector(>=63)`) and `meta4` (`u64vector(>=4)`) enable
;; zero-allocation hot-loop reuse!
(def (h21-compact-draft-wave forced-u32 memo-u32
                             max-w: (max-w : :fixnum := +smt-max-draft+)
                             forced-len: (fl : :fixnum := -1)
                             memo-len: (ml : :fixnum := -1)
                             out-wave: (ow-opt :? :t := #f)
                             meta4: (m4-opt :? :t := #f))
  (let* ((nf (if (fx< fl 0) (if forced-u32 (u32vector-length forced-u32) 0) fl))
         (nm (if (fx< ml 0) (if memo-u32   (u32vector-length memo-u32)   0) ml))
         (cap (fxmin (fxmax 0 max-w) +smt-max-draft+))
         (ow (or ow-opt (make-u32vector (fxmax 1 cap) 0)))
         (m4 (or m4-opt (make-u64vector 4 0))))
    (let-values (((wl fc mc fmask) (h21-compact-draft-raw! forced-u32 nf memo-u32 nm max-w ow m4)))
      (values wl fc mc fmask ow))))

;; Exact greedy `Audit0ULP` verification over a compacted H21 wave (`0.0000%` decay).
(def (h21-verify-compacted-wave wave-u32 (wave-len : :fixnum) target-u32)
  (let* ((acc (h21-verify-compacted-count wave-u32 target-u32 wave-len))
         (out-n (fx+ acc 1))
         (emitted (make-u32vector out-n)))
    (do ((i 0 (fx+ i 1))) ((fx= i acc))
      (u32vector-set! emitted i (u32vector-ref wave-u32 i)))
    (u32vector-set! emitted acc (u32vector-ref target-u32 acc))
    (values acc emitted)))
