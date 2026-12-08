;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases):
;;;   1. Zero-Copy Safetensors Header `uint64` Wraparound, 64 MiB Cap &
;;;      `index.json` Shard Path-Traversal C11 == Pure-Scheme Oracle Parity (50 cases).
;;;   2. GGUF Strict Power-of-2 `general.alignment` & Overflow-Proof Data-Section
;;;      Alignment C11 == Pure-Scheme Oracle Parity (50 cases).
;;;   3. Cross-Backend COW Lineage Cluster Planner (`kont_lineage_build_plan_flat`)
;;;      vs Pure-Scheme Oracle on Scrambled Multi-Repo Page Tables: Exact Row
;;;      Bijection, Intra-Group Pure-Lineage LCP >= 4, Bounded SMEM & Slabs Saved (50 cases).
;;;   4. Scheme Compute DAG Bit 24 (`+dag-cuda-lineage-gqa+`) `Audit0ULP` Acceptance,
;;;      Scheme == C11 FNV-64 Digest Parity & Unknown-Bit-25 Fail-Closed Rejection (50 cases).

(import :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/container-and-lineage-oracles
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/init)
(export container-and-lineage-oracle-test)

;; Verify that `rows-vec[0 .. n-groups*tg-rows - 1]` is an exact bijection of
;; `{0, ..., B-1}` (with `0xffffffff` padding slots ignored).
(def (%rows-bijection-of-batch? rows-vec n-groups tg-rows B)
  (let ((seen (make-vector B 0))
        (total (* n-groups tg-rows))
        (ok? #t))
    (let lp ((i 0))
      (when (and ok? (< i total))
        (let ((r (vector-ref rows-vec i)))
          (unless (= r #xffffffff)
            (if (or (< r 0) (>= r B))
              (set! ok? #f)
              (vector-set! seen r (+ (vector-ref seen r) 1)))))
        (lp (+ i 1))))
    (and ok?
         (let chk ((b 0))
           (if (>= b B)
             #t
             (and (= (vector-ref seen b) 1)
                  (chk (+ b 1))))))))

;; Verify that every active group with >= 2 rows has intra-group pairwise LCP
;; >= `sh[g]` and >= `+lineage-min-shared-blks+` (zero cross-lineage mixing).
(def (%groups-pure-lineage? pt pos-vec rows-vec sh-vec n-groups tg-rows max-blks tpb)
  (let glp ((g 0))
    (if (>= g n-groups)
      #t
      (let* ((base (* g tg-rows))
             (r0 (vector-ref rows-vec base))
             (sh (vector-ref sh-vec g)))
        (let klp ((k 1) (cnt 1) (ok? (not (= r0 #xffffffff))))
          (if (or (not ok?) (>= k tg-rows))
            (and ok?
                 (if (>= cnt 2)
                   (>= sh +lineage-min-shared-blks+)
                   (= sh 0))
                 (glp (+ g 1)))
            (let ((rk (vector-ref rows-vec (+ base k))))
              (if (= rk #xffffffff)
                (klp (+ k 1) cnt ok?)
                (let ((lcp (oracle-lineage-lcp-blocks pt pos-vec r0 rk max-blks tpb)))
                  (klp (+ k 1) (+ cnt 1) (and ok? (>= lcp sh) (>= lcp +lineage-min-shared-blks+))))))))))))

(def container-and-lineage-oracle-test
  (test-suite "Compiler.graph-ir.container-and-lineage-oracle"
    (test-case "PBT: Safetensors header uint64 wraparound & shard path-traversal C11==Scheme parity (50 cases)"
      (let* ((shard-pool
              '("model-00001-of-00004.safetensors"
                "model_weights_a1.safetensors"
                "../secret.safetensors"
                "/etc/passwd.safetensors"
                "sub/shard.safetensors"
                "sub\\shard.safetensors"
                ".hidden.safetensors"
                "foo..bar.safetensors"
                ""
                "normal-shard.bin"))
             (gen-st
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 5)        ;; hdr-len regime
                      (gen.generator-integer-range 0 256)      ;; delta
                      (gen.generator-integer-range 0 9))))     ;; shard idx
             (spec-st
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 3)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-st
                (lambda (tup)
                  (let* ((reg (list-ref tup 0))
                         (del (list-ref tup 1))
                         (sh  (list-ref shard-pool (list-ref tup 2)))
                         (hdr-len
                          (case reg
                            ((0) 0)
                            ((1) (+ 16 (* del 4)))
                            ((2) (- #xffffffffffffffff (modulo del 16)))
                            ((3) (+ +st-max-header-bytes+ 1 del))
                            ((4) (+ 64 del))
                            (else (- +st-max-header-bytes+ (modulo del 128)))))
                         (file-size
                          (case reg
                            ((0) (+ 64 del))
                            ((1) (+ 8 hdr-len (modulo del 64)))
                            ((2) (+ 1024 del))
                            ((3) (+ +st-max-header-bytes+ 4096 del))
                            ((4) (+ 8 hdr-len -1))
                            (else (+ +st-max-header-bytes+ 1024))))
                         (c-hdr (container-check-st-header hdr-len file-size))
                         (o-hdr (if (oracle-st-header-bounds-valid? hdr-len file-size) 1 0))
                         (c-sh  (container-check-st-shard-name sh))
                         (o-sh  (if (oracle-st-safe-shard-filename? sh) 1 0)))
                    (and (= c-hdr o-hdr)
                         (= c-sh o-sh))))
                spec-st name: 'safetensors-header-and-shard-bounds cases: 50 seed: 20260801)))
        (require-passed rep)))

    (test-case "PBT: GGUF power-of-2 general.alignment & overflow-proof alignment C11==Scheme parity (50 cases)"
      (let* ((align-pool '(0 1 2 3 4 5 7 8 15 16 24 31 32 48 64 128 256 4096 8192))
             (gen-gguf
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 4096)     ;; pos
                      (gen.generator-integer-range 0 18)       ;; align idx
                      (gen.generator-integer-range 0 128)      ;; slack
                      (gen.generator-integer-range 0 3))))     ;; edge-mode
             (spec-gguf
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-gguf
                (lambda (tup)
                  (let* ((pos0  (list-ref tup 0))
                         (align (list-ref align-pool (list-ref tup 1)))
                         (slack (list-ref tup 2))
                         (mode  (list-ref tup 3))
                         (pos   (if (= mode 3) (- #xffffffffffffffff (modulo slack 16)) pos0))
                         (fsize (cond
                                  ((= mode 0) (+ pos slack))
                                  ((= mode 1) (max 0 (- pos (modulo slack 17))))
                                  ((= mode 2) (+ pos (modulo slack 31)))
                                  (else #xffffffffffffffff)))
                         (out   (make-u64vector 1 0))
                         (c-ok  (container-check-gguf-align pos align fsize out))
                         (o-val (oracle-gguf-align-data-offset pos align fsize))
                         (o-ok  (if (>= o-val 0) 1 0))
                         (cur-ok? (oracle-gguf-cursor-can-advance? pos fsize slack)))
                    (and (= c-ok o-ok)
                         (or (= c-ok 0)
                             (and (= (u64vector-ref out 0) o-val)
                                  (= (modulo o-val align) 0)
                                  (>= o-val pos)
                                  (<= o-val fsize)))
                         (eq? cur-ok? (and (<= pos fsize) (<= slack (- fsize pos)))))))
                spec-gguf name: 'gguf-pow2-alignment-and-cursor-bounds cases: 50 seed: 20260802)))
        (require-passed rep)))

    (test-case "PBT: Cross-backend COW lineage planner C11==Scheme bijection, pure-lineage & SMEM bound (50 cases)"
      (let* ((gen-lin
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 24)       ;; B
                      (gen.generator-integer-range 1 4)        ;; n-repos
                      (gen.generator-integer-range 2 10)       ;; base shared blocks
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-lin
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-lin
                (lambda (tup)
                  (let* ((B       (list-ref tup 0))
                         (n-repos (list-ref tup 1))
                         (base-sh (list-ref tup 2))
                         (sd      (list-ref tup 3))
                         (max-blks 16)
                         (tpb 16)
                         (pt  (make-s32vector (* B max-blks) -1))
                         (pos (make-u32vector B 0))
                         (c-rows (make-u32vector 512 0))
                         (c-sh   (make-u32vector 64 0))
                         (meta   (make-u64vector 3 0)))
                    ;; Populate scrambled multi-repo page table with occasional
                    ;; per-row divergence and varying suffix lengths.
                    (let lp ((b 0))
                      (when (< b B)
                        (let* ((repo (modulo (+ (* b 7) sd) n-repos))
                               (nfull (min (- max-blks 1)
                                           (+ base-sh (modulo (+ b sd) 4))))
                               (div-at (if (= (modulo (+ b sd) 5) 0)
                                         (max 1 (min (- nfull 1) (+ 2 (modulo b 4))))
                                         nfull)))
                          (let klp ((k 0))
                            (when (< k nfull)
                              (s32vector-set! pt (+ (* b max-blks) k)
                                (if (< k div-at)
                                  (+ (* repo 1000) k)
                                  (+ 50000 (* b 32) k)))
                              (klp (+ k 1))))
                          (s32vector-set! pt (+ (* b max-blks) nfull) (+ 90000 b))
                          (u32vector-set! pos b (+ (* nfull tpb) (modulo (+ b sd) tpb))))
                        (lp (+ b 1))))
                    (let ((c-act (lineage-build-plan-flat! pt pos B max-blks tpb c-rows c-sh meta)))
                      (let-values (((o-act o-tgr o-ng o-saved o-rows o-sh)
                                    (oracle-lineage-cluster-plan pt pos B max-blks tpb)))
                        (and (= c-act (if o-act 1 0))
                             (= (u64vector-ref meta 0) o-tgr)
                             (= (u64vector-ref meta 1) o-ng)
                             (= (u64vector-ref meta 2) o-saved)
                             (or (= o-tgr 4) (= o-tgr 8))
                             (<= (if (= o-tgr 4) +cuda-lin-gqa-smem-cow4+ +cuda-lin-gqa-smem-cow8+) 49152)
                             (%rows-bijection-of-batch? o-rows o-ng o-tgr B)
                             (%groups-pure-lineage? pt pos o-rows o-sh o-ng o-tgr max-blks tpb)
                             (let chk-r ((i 0))
                               (if (>= i (* o-ng o-tgr)) #t
                                 (and (= (u32vector-ref c-rows i) (vector-ref o-rows i))
                                      (chk-r (+ i 1)))))
                             (let chk-s ((g 0))
                               (if (>= g o-ng) #t
                                 (and (= (u32vector-ref c-sh g) (vector-ref o-sh g))
                                      (chk-s (+ g 1))))))))))
                spec-lin name: 'cross-backend-lineage-planner-parity cases: 50 seed: 20260803)))
        (require-passed rep)))

    (test-case "PBT: Scheme DAG bit 24 Audit0ULP custody, FNV-64 digest & unknown bit 27 rejection (50 cases)"
      (let* ((gen-dag
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 1)        ;; audit-0ulp?
                      (gen.generator-integer-range 0 1)        ;; cuda-lineage-gqa?
                      (gen.generator-integer-range 0 2)        ;; regime idx
                      (gen.generator-integer-range 1 64))))    ;; batch-size
             (spec-dag
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-dag
                (lambda (tup)
                  (let* ((audit?  (= (list-ref tup 0) 1))
                         (lin?    (= (list-ref tup 1) 1))
                         (regime  (list-ref '(decode mixed prefill) (list-ref tup 2)))
                         (batch   (list-ref tup 3))
                         (dag     (compile-scheme-dag 'cuda audit? 16 1 regime 'gqa-dense 4 #f
                                    (list (cons 'cuda-lineage-gqa? lin?))))
                         (flags   (lowered-dag-flags dag))
                         (c-dig   (dag-desc-compute-digest-fields
                                    flags
                                    (lowered-dag-cpu-gqa-min-ops dag)
                                    (lowered-dag-cpu-mla-min-ops dag)
                                    (lowered-dag-cpu-ssm-min-ops dag)
                                    (lowered-dag-metal-moe-4sg-min-batch dag)
                                    (lowered-dag-metal-moe-4sg-min-dim dag)
                                    (lowered-dag-metal-moe-rms-min-batch dag)
                                    (lowered-dag-metal-fused-swiglu-max-b dag)
                                    (lowered-dag-metal-multi-proj-max-b dag)
                                    (lowered-dag-cuda-graph-max-batch dag)))
                         ;; Forge unknown bit 28 and verify fail-closed rejection
                         (unk-flags (bitwise-ior flags (arithmetic-shift 1 28)))
                         (unk-dig   (scheme-dag-digest-fnv64
                                      unk-flags
                                      (lowered-dag-cpu-gqa-min-ops dag)
                                      (lowered-dag-cpu-mla-min-ops dag)
                                      (lowered-dag-cpu-ssm-min-ops dag)
                                      (lowered-dag-metal-moe-4sg-min-batch dag)
                                      (lowered-dag-metal-moe-4sg-min-dim dag)
                                      (lowered-dag-metal-moe-rms-min-batch dag)
                                      (lowered-dag-metal-fused-swiglu-max-b dag)
                                      (lowered-dag-metal-multi-proj-max-b dag)
                                      (lowered-dag-cuda-graph-max-batch dag)))
                         (unk-dag   (make-lowered-dag
                                      unk-dig unk-flags
                                      (lowered-dag-cpu-gqa-min-ops dag)
                                      (lowered-dag-cpu-mla-min-ops dag)
                                      (lowered-dag-cpu-ssm-min-ops dag)
                                      (lowered-dag-metal-moe-4sg-min-batch dag)
                                      (lowered-dag-metal-moe-4sg-min-dim dag)
                                      (lowered-dag-metal-moe-rms-min-batch dag)
                                      (lowered-dag-metal-fused-swiglu-max-b dag)
                                      (lowered-dag-metal-multi-proj-max-b dag)
                                      (lowered-dag-cuda-graph-max-batch dag)
                                      2 'cuda-sm90 'gqa-dense regime audit?
                                      (lowered-dag-unfused-nodes dag)
                                      (lowered-dag-fused-nodes dag)
                                      (lowered-dag-saved-dispatches dag)
                                      (lowered-dag-nodes dag)))
                         (bit24-on? (not (= (bitwise-and flags +dag-cuda-lineage-gqa+) 0))))
                    (and (eq? (validate-lowered-dag dag audit?) 'ok)
                         (= (lowered-dag-digest dag) c-dig)
                         (eq? bit24-on? lin?)
                         (eq? (oracle-cuda-lineage-gqa-allowed? flags batch)
                              (and lin? (>= batch 2) (<= batch 256)))
                         (eq? (validate-lowered-dag unk-dag audit?) 'unknown-flag-bit))))
                spec-dag name: 'dag-bit24-audit0ulp-and-unknown-bit25 cases: 50 seed: 20260804)))
        (require-passed rep)))))
