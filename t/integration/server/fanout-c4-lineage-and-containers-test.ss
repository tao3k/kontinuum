;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: Zero-Copy Container Bounds, Cross-Backend COW
;;; Lineage Planner, Persistent-Pool fan-out Batch C4 Graph-KV Linearization, &
;;; Scheme Compute DAG Bit 22 (`KONT_DAG_CUDA_LINEAGE_GQA`).

(import :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :std/test
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/container-and-lineage-oracles
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep)

(export fanout-c4-lineage-and-containers-test)

(def (%make-agent-c4-dag (idx : :fixnum))
  (let* ((repo (modulo idx 4))
         (rstr (number->string repo))
         (istr (number->string idx))
         (nodes
          (list
            (vector "spine-root" 0 0 #t '() '()
                    (list 'kv (cons 'role "system") (cons 'tenant repo)
                          (cons 'policy "strict-0ulp-custody")) #f)
            (vector (string-append "repo-" rstr) 1 1 #t '("spine-root") '()
                    (list 'kv (cons 'repo rstr) (cons 'schema "sql+json+rust")) #f)
            (vector (string-append "fact-old-" istr) 2 1 #f
                    (list (string-append "repo-" rstr)) '()
                    (list 'kv (cons 'quote 100) (cons 'stale #t)) #f)
            (vector (string-append "fact-new-" istr) 2 2 #f
                    (list (string-append "fact-old-" istr)) '()
                    (list 'kv (cons 'quote (+ 200 idx)) (cons 'stale #f))
                    (string-append "fact-old-" istr))
            (vector (string-append "mixin-a-" istr) 2 2 #f
                    (list (string-append "repo-" rstr)) '()
                    (list 'kv (cons 'tool "verify_lineage") (cons 'agent idx)) #f)
            (vector (string-append "query-" istr) 3 3 #f
                    (list (string-append "fact-new-" istr)
                          (string-append "mixin-a-" istr))
                    (list (string-append "fact-new-" istr))
                    (list 'kv (cons 'task "c4-diamond-rebase") (cons 'seq idx)) #f))))
    (vector (string-append "query-" istr)
            nodes
            (case (modulo idx 3)
              ((0) 'compact-canonical)
              ((1) 'canonical-sexpr)
              (else 'sorted-json)))))

(def fanout-c4-lineage-and-containers-test
  (test-suite "Container Security, Cross-Backend COW Lineage Planner, fan-out C4 DAG Batch & CUDA Lineage-GQA"
    (test-case "C11 container security guards match pure-Scheme oracles on adversarial inputs"
      (let ((out (make-u64vector 1 0)))
        ;; Safetensors uint64 wraparound & 64 MiB cap
        (check (= (container-check-st-header 0 1024) 0) => #t)
        (check (= (container-check-st-header #xffffffffffffffff 1024) 0) => #t)
        (check (= (container-check-st-header (- #xffffffffffffffff 7) 1024) 0) => #t)
        (check (= (container-check-st-header (+ +st-max-header-bytes+ 1) (+ +st-max-header-bytes+ 1024)) 0) => #t)
        (check (= (container-check-st-header 64 72) 1) => #t)
        (check (oracle-st-header-bounds-valid? 64 72) => #t)
        (check (oracle-st-header-bounds-valid? (- #xffffffffffffffff 7) 1024) => #f)
        ;; Safetensors shard path traversal rejection
        (for-each
          (lambda (name)
            (check (= (container-check-st-shard-name name)
                      (if (oracle-st-safe-shard-filename? name) 1 0))
                   => #t))
          '("model-00001-of-00004.safetensors"
            "../etc/passwd.safetensors"
            "/etc/passwd.safetensors"
            "sub/shard.safetensors"
            "sub\\shard.safetensors"
            ".hidden.safetensors"
            "a..b.safetensors"
            ""))
        ;; GGUF power-of-2 general.alignment & overflow-proof alignment
        (check (= (container-check-gguf-align 100 3 4096 out) 0) => #t)
        (check (= (oracle-gguf-align-data-offset 100 3 4096) -1) => #t)
        (check (= (container-check-gguf-align 4090 32 4095 out) 0) => #t)
        (check (= (container-check-gguf-align 100 32 4096 out) 1) => #t)
        (check (= (u64vector-ref out 0) 128) => #t)
        (check (= (oracle-gguf-align-data-offset 100 32 4096) 128) => #t)))

    (test-case "C11 cross-backend lineage planner matches pure-Scheme oracle on scrambled 3-repo cow4 & 2-repo cow8"
      (let* ((B 12)
             (max-blks 16)
             (pt (make-s32vector (* B max-blks) -1))
             (pos (make-u32vector B 0))
             (c-rows (make-u32vector 512 0))
             (c-sh (make-u32vector 64 0))
             (meta (make-u64vector 3 0)))
        (let lp ((b 0))
          (when (< b B)
            (let ((repo (modulo b 3)))
              (let klp ((k 0))
                (when (< k 6)
                  (s32vector-set! pt (+ (* b max-blks) k) (+ (* repo 100) k))
                  (klp (+ k 1))))
              (when (= b 6)
                (s32vector-set! pt (+ (* b max-blks) 5) 999))
              (s32vector-set! pt (+ (* b max-blks) 6) (+ 500 b))
              (u32vector-set! pos b (+ (* 6 16) (modulo b 7))))
            (lp (+ b 1))))
        (let ((c-act (lineage-build-plan-flat! pt pos B max-blks 16 c-rows c-sh meta)))
          (let-values (((o-act o-tgr o-ng o-saved o-rows o-sh)
                        (oracle-lineage-cluster-plan pt pos B max-blks 16)))
            (check (= c-act 1) => #t)
            (check o-act => #t)
            (check (= (u64vector-ref meta 0) o-tgr) => #t)
            (check (= (u64vector-ref meta 1) o-ng) => #t)
            (check (= (u64vector-ref meta 2) o-saved) => #t)
            (check (= o-saved 51) => #t)
            (let clp ((i 0))
              (when (< i (* o-ng o-tgr))
                (check (= (u32vector-ref c-rows i) (vector-ref o-rows i)) => #t)
                (clp (+ i 1))))
            (let glp ((g 0))
              (when (< g o-ng)
                (check (= (u32vector-ref c-sh g) (vector-ref o-sh g)) => #t)
                (glp (+ g 1))))))))

    (test-case "fanout-compile-c4-dags! matches W=1 == W=4 bit-for-bit with lossless Epoch Rebase"
      (let* ((R 16)
             (dags (let ((v (make-vector R #f)))
                     (let lp ((i 0))
                       (when (< i R)
                         (vector-set! v i (%make-agent-c4-dag i))
                         (lp (+ i 1))))
                     v))
             (w1-wire (make-vector R ""))
             (w1-hash (make-u64vector R 0))
             (w1-cnts (make-s32vector R 0))
             (w4-wire (make-vector R ""))
             (w4-hash (make-u64vector R 0))
             (w4-cnts (make-s32vector R 0))
             (before-waves (fanout-c4-compile-waves-count)))
        (check (= (fanout-compile-c4-dags! dags w1-wire w1-hash w1-cnts 2 1) R) => #t)
        (check (= (fanout-compile-c4-dags! dags w4-wire w4-hash w4-cnts 2 4) R) => #t)
        (check (> (fanout-c4-compile-waves-count) before-waves) => #t)
        (let lp ((r 0))
          (when (< r R)
            ;; 6 raw nodes -> 1 dead superseded `fact-old-*` dropped by lossless Epoch Rebase -> 5 emitted nodes!
            (check (= (s32vector-ref w1-cnts r) 5) => #t)
            (check (= (s32vector-ref w4-cnts r) 5) => #t)
            (check (= (u64vector-ref w1-hash r) (u64vector-ref w4-hash r)) => #t)
            (check (string=? (vector-ref w1-wire r) (vector-ref w4-wire r)) => #t)
            (lp (+ r 1))))
        (shutdown-default-actor-pool!)))

    (test-case "Scheme Compute DAG bit 24 (`+dag-cuda-lineage-gqa+`) lowering, Audit0ULP acceptance & C11 digest parity"
      (let* ((d-on  (compile-scheme-dag 'cuda #t 16 1 'decode 'gqa-dense 4 #f '()))
             (d-off (compile-scheme-dag 'cuda #t 16 2 'decode 'gqa-dense 4 #f
                                        '((cuda-lineage-gqa? . #f)))))
        (check (eq? (validate-lowered-dag d-on #t) 'ok) => #t)
        (check (eq? (validate-lowered-dag d-off #t) 'ok) => #t)
        (check (oracle-cuda-lineage-gqa-allowed? (lowered-dag-flags d-on) 12) => #t)
        (check (oracle-cuda-lineage-gqa-allowed? (lowered-dag-flags d-on) 1) => #f)
        (check (oracle-cuda-lineage-gqa-allowed? (lowered-dag-flags d-off) 12) => #f)
        (check (= (lowered-dag-digest d-on)
                  (dag-desc-compute-digest-fields
                    (lowered-dag-flags d-on)
                    (lowered-dag-cpu-gqa-min-ops d-on)
                    (lowered-dag-cpu-mla-min-ops d-on)
                    (lowered-dag-cpu-ssm-min-ops d-on)
                    (lowered-dag-metal-moe-4sg-min-batch d-on)
                    (lowered-dag-metal-moe-4sg-min-dim d-on)
                    (lowered-dag-metal-moe-rms-min-batch d-on)
                    (lowered-dag-metal-fused-swiglu-max-b d-on)
                    (lowered-dag-metal-multi-proj-max-b d-on)
                    (lowered-dag-cuda-graph-max-batch d-on)))
               => #t)))))
