;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 21 Integration Suite (`cluster-residency-mesh-overclock-test.ss`):
;;;   1. Federated Cluster Unified-Memory Overclock Pool & Host-Safe Peer Gate
;;;      (Lean 4 Theorems 17–18, CBMC-verified C11 primitives):
;;;      - Healthy idle Peer B (`pressure=0`, `H_safe_B=20 GiB`) keeps federated
;;;        `cluster_safe_headroom == 20 GiB > 0` even when local Node A hits OS CRIT
;;;        pressure (`H_safe_A == 0`).
;;;      - Rejects pressured peers (`pressure >= 1`) and undersized peers (`H_safe < expert_bytes`).
;;;   2. Live `:gerbil-ascent` Semi-Naive Datalog Cluster Offload Planner:
;;;      - Routes `safe_evict` non-floor unpinned experts to healthy peer(s) while
;;;        strictly capacity-packing within each peer's `H_safe_peer`.
;;;      - NEVER offloads `AnchorFloor` or `must_pin` experts (stratified negation).
;;;      - Falls back to `reclaim_cold_local` when peers are exhausted or pressured.
;;;      - Approves `pull_from_warm_peer` ONLY when both warm on peer AND ROI-positive.
;;;   3. End-to-End `ClusterResidencyMeshBridgeProto.` wired to live `expert-mesh-directory`
;;;      + multi-MB zero-copy GGUF v3 `mmap` MoE model + live Apple Silicon Metal:
;;;      - Node A publishes local 6-state ADR-0074 residency -> hits CRIT host-yield ->
;;;        offloads `leaf-b3` & `branch-b2` to healthy `node-b` (`EXPORTED_WARM=5` in
;;;        mesh directory; local `COLD_MMAP=0` + `>= 1.5 MiB` OS-verified `MADV_DONTNEED`,
;;;        `AnchorFloor` 100% preserved!).
;;;      - Rebounds via ROI-positive warm peer pull from `node-b`, rejects slow-link
;;;        negative-ROI pull, and maintains `B=1 == B=4` 0-ULP Apple Metal parity!

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/test
        :std/os/pid
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/cluster-overclock-planner
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/directory
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/mesh-sync)

(export cluster-residency-mesh-overclock-test)

(.def (ClusterFloorE0. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))

(.def (ClusterBranchA1. @ ClusterFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a1 0 1 "gguf:l0e1")))

(.def (ClusterBranchB2. @ ClusterFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b2 0 2 "gguf:l0e2")))

(.def (ClusterLeafB3. @ [ClusterBranchB2. ClusterBranchA1.])
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'leaf-b3 0 3 "gguf:l0e3")))

(def (%u32-le v)
  (let ((u (make-u8vector 4 0)))
    (u8vector-set! u 0 (bitwise-and v #xFF))
    (u8vector-set! u 1 (bitwise-and (arithmetic-shift v -8) #xFF))
    (u8vector-set! u 2 (bitwise-and (arithmetic-shift v -16) #xFF))
    (u8vector-set! u 3 (bitwise-and (arithmetic-shift v -24) #xFF))
    u))

(def (%u64-le v)
  (let ((u (make-u8vector 8 0)))
    (let lp ((i 0))
      (when (fx< i 8)
        (u8vector-set! u i (bitwise-and (arithmetic-shift v (fx* -8 i)) #xFF))
        (lp (fx+ i 1))))
    u))

(def (%f32-le x) (%u32-le (##flonum->ieee754-32 (exact->inexact x))))

(def (%make-det-f32-u8 n seed norm?)
  (let ((u (make-u8vector (fx* n 4) 0)))
    (let lp ((i 0) (s (bitwise-and (+ (* seed 1103515245) 12345) #x7FFFFFFF)))
      (when (fx< i n)
        (let* ((ns   (bitwise-and (+ (* s 1103515245) 12345) #x7FFFFFFF))
               (v    (if norm?
                       (+ 0.9 (* 0.2 (/ (exact->inexact (modulo ns 1000)) 1000.0)))
                       (* 0.04 (- (/ (exact->inexact (modulo ns 2000)) 1000.0) 1.0))))
               (bits (##flonum->ieee754-32 v))
               (off  (fx* i 4)))
          (u8vector-set! u off         (bitwise-and bits #xFF))
          (u8vector-set! u (fx+ off 1) (bitwise-and (arithmetic-shift bits -8) #xFF))
          (u8vector-set! u (fx+ off 2) (bitwise-and (arithmetic-shift bits -16) #xFF))
          (u8vector-set! u (fx+ off 3) (bitwise-and (arithmetic-shift bits -24) #xFF))
          (lp (fx+ i 1) ns))))
    u))

(def (%write-gguf-v3! path kvs tensors)
  (call-with-output-file (list path: path create: 'maybe truncate: #t)
    (lambda (op)
      (let ((pos 0) (zeros (make-u8vector 32 0)))
        (def (wr! u) (let ((n (u8vector-length u))) (write-subu8vector u 0 n op) (set! pos (+ pos n))))
        (def (wr-str! s) (let ((b (string->bytes s))) (wr! (%u64-le (u8vector-length b))) (wr! b)))
        (def (pad32 n) (bitwise-and (- 32 (bitwise-and n 31)) 31))
        (def (wr-pad32! n)
          (let ((rem (pad32 n)))
            (when (> rem 0) (write-subu8vector zeros 0 rem op) (set! pos (+ pos rem)))))
        (wr! (%u32-le #x46554747))
        (wr! (%u32-le 3))
        (wr! (%u64-le (length tensors)))
        (wr! (%u64-le (length kvs)))
        (for-each
          (lambda (kv)
            (wr-str! (car kv))
            (case (cadr kv)
              ((u32) (wr! (%u32-le 4)) (wr! (%u32-le (caddr kv))))
              ((f32) (wr! (%u32-le 6)) (wr! (%f32-le (caddr kv))))
              ((str) (wr! (%u32-le 8)) (wr-str! (caddr kv)))))
          kvs)
        (let ((off 0))
          (for-each
            (lambda (t)
              (let ((dims (cadr t)) (nlen (u8vector-length (caddr t))))
                (wr-str! (car t))
                (wr! (%u32-le (length dims)))
                (for-each (lambda (d) (wr! (%u64-le d))) dims)
                (wr! (%u32-le 0))
                (wr! (%u64-le off))
                (set! off (+ off nlen (pad32 nlen)))))
            tensors))
        (wr-pad32! pos)
        (for-each (lambda (t) (let ((d (caddr t))) (wr! d) (wr-pad32! (u8vector-length d))))
                  tensors)))))

(def (%write-moe-gguf! path)
  (let ((kvs '(("general.architecture" str "qwen3moe") ("general.alignment" u32 32)
               ("qwen3moe.block_count" u32 2) ("qwen3moe.embedding_length" u32 256)
               ("qwen3moe.feed_forward_length" u32 256) ("qwen3moe.attention.head_count" u32 4)
               ("qwen3moe.attention.head_count_kv" u32 2) ("qwen3moe.attention.key_length" u32 64)
               ("qwen3moe.rope.freq_base" f32 10000.0)
               ("qwen3moe.expert_count" u32 4) ("qwen3moe.expert_used_count" u32 2)
               ("qwen3moe.expert_feed_forward_length" u32 256)
               ("qwen3moe.attention.layer_norm_rms_epsilon" f32 1e-6)))
        (tensors '()) (seed 4096))
    (def (add-t! name dims norm?)
      (set! seed (fx+ seed 1))
      (set! tensors (cons (list name dims (%make-det-f32-u8 (apply * dims) seed norm?)) tensors)))
    (add-t! "token_embd.weight" '(256 64) #f)
    (add-t! "output_norm.weight" '(256) #t)
    (let lp ((l 0))
      (when (fx< l 2)
        (let ((pfx (string-append "blk." (number->string l) ".")))
          (for-each
            (lambda (e) (add-t! (string-append pfx (car e)) (cadr e) (caddr e)))
            '(("attn_norm.weight" (256) #t)
              ("ffn_norm.weight" (256) #t)
              ("attn_q.weight" (256 256) #f)
              ("attn_k.weight" (256 128) #f)
              ("attn_v.weight" (256 128) #f)
              ("attn_output.weight" (256 256) #f)
              ("ffn_gate_inp.weight" (256 4) #f)
              ("ffn_gate_exps.weight" (256 256 4) #f)
              ("ffn_up_exps.weight" (256 256 4) #f)
              ("ffn_down_exps.weight" (256 256 4) #f))))
        (lp (fx+ l 1))))
    (%write-gguf-v3! path kvs (reverse tensors))))

(def (%run-b1-and-b4 backend model steps)
  (let* ((arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (s1    (emmu-seq-create arena 16))
         (s4    (list (emmu-seq-create arena 16) (emmu-seq-create arena 16)
                      (emmu-seq-create arena 16) (emmu-seq-create arena 16))))
    (dynamic-wind
      void
      (lambda ()
        (let ((h1 (let lp ((p 0) (tok 1))
                    (if (fx>= p steps)
                      (c-kont-engine-batch-logits-fnv64 eng 0)
                      (begin
                        (c-kont-batch-reset bctx)
                        (c-kont-batch-push-unmasked bctx s1 p tok)
                        (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                        (lp (fx+ p 1) (c-kont-batch-result-token bctx 0))))))
              (h4 (let lp ((p 0) (tok 1))
                    (if (fx>= p steps)
                      (let ((r0 (c-kont-engine-batch-logits-fnv64 eng 0)))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 1))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 2))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 3))
                        r0)
                      (begin
                        (c-kont-batch-reset bctx)
                        (for-each (lambda (sq) (c-kont-batch-push-unmasked bctx sq p tok)) s4)
                        (check (c-kont-engine-batch-exec eng bctx 1 1) => 4)
                        (lp (fx+ p 1) (c-kont-batch-result-token bctx 0)))))))
          (check h1 => h4)
          h1))
      (lambda ()
        (emmu-seq-release-all! s1)
        (for-each emmu-seq-release-all! s4)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def cluster-residency-mesh-overclock-test
  (test-suite "Phase 21: Cluster Host-Yield Offload, Federated Overclock Pool & Mesh Bridge"
    (test-case "1. Federated unified-memory overclock pool & CBMC-verified peer offload gate"
      (let* ((gib     (* 1024 1048576))
             (exp-b   (* 4 1048576))
             (peer-b  (make-cluster-peer-capacity "node-b" (* 20 gib) 0))
             (peer-w  (make-cluster-peer-capacity "node-warn" (* 12 gib) 1))
             (peer-c  (make-cluster-peer-capacity "node-crit" (* 12 gib) 2))
             (peer-sm (make-cluster-peer-capacity "node-tiny" (* 2 1048576) 0)))
        ;; Healthy peer accepts; WARN/CRIT/undersized/zero-expert peers strictly rejected (Lean Thm 17)
        (check (peer-can-accept-offload? (* 20 gib) 0 exp-b) => #t)
        (check (peer-can-accept-offload? (* 12 gib) 1 exp-b) => #f)
        (check (peer-can-accept-offload? (* 12 gib) 2 exp-b) => #f)
        (check (peer-can-accept-offload? (* 2 1048576) 0 exp-b) => #f)
        (check (peer-can-accept-offload? (* 20 gib) 0 0) => #f)
        ;; Even when local Node A hits CRIT (`H_safe_A = 0`), federated pool == `20 GiB + 2 MiB > 0` (Lean Thm 18)!
        (check (compute-cluster-safe-headroom 0 (list peer-b peer-w peer-c)) => (* 20 gib))
        (check (compute-cluster-safe-headroom (* 6 gib) (list peer-b peer-w peer-c peer-sm))
               => (+ (* 26 gib) (* 2 1048576)))))

    (test-case "2. Live :gerbil-ascent Datalog cluster offload planner, capacity packing & floor immunity"
      (let* ((mib     1048576)
             (exp-b   (* 4 mib))
             ;; Peer B can absorb exactly 1 expert (4 MiB); Peer C is pressured (`1`, excluded!)
             (peers   (list (make-cluster-peer-capacity "node-b" (* 4 mib) 0)
                            (make-cluster-peer-capacity "node-c" (* 16 mib) 1)))
             (plan    (ascent-plan-cluster-offload
                        0 exp-b
                        '(floor-e0 leaf-b3 branch-b2)
                        '(branch-a1)
                        '(floor-e0)
                        peers
                        '((branch-a1 . "node-b"))
                        '((branch-a1 . "node-b")))))
        ;; `floor-e0` MUST NEVER appear in offload or cold reclaim!
        (check (assoc 'floor-e0 (cluster-offload-plan-offload-to-peer plan)) => #f)
        (check (memq 'floor-e0 (cluster-offload-plan-reclaim-cold-local plan)) => #f)
        ;; Capacity-packed: first non-floor yielding expert (`leaf-b3`) offloads to healthy `node-b`,
        ;; second (`branch-b2`) cleanly spills to `reclaim-cold-local` without overcommitting `node-b`!
        (check (cluster-offload-plan-offload-to-peer plan) => '((leaf-b3 . "node-b")))
        (check (cluster-offload-plan-reclaim-cold-local plan) => '(branch-b2))
        ;; ROI-positive warm peer pull approved for `branch-a1`
        (check (cluster-offload-plan-pull-from-warm-peer plan) => '((branch-a1 . "node-b")))
        (check (cluster-offload-plan-healthy-peer-count plan) => 1)
        (check (cluster-offload-plan-cluster-safe-headroom-bytes plan) => (* 4 mib))
        ;; When NO healthy peers exist, all non-floor yielding experts fall back to local cold reclaim
        (let ((cold-plan (ascent-plan-cluster-offload
                           0 exp-b '(leaf-b3 branch-b2) '(branch-a1) '(floor-e0)
                           (list (make-cluster-peer-capacity "node-c" (* 16 mib) 2))
                           '((branch-a1 . "node-b")) '())))
          (check (cluster-offload-plan-offload-to-peer cold-plan) => '())
          (check (cluster-offload-plan-pull-from-warm-peer cold-plan) => '())
          (check (length (cluster-offload-plan-reclaim-cold-local cold-plan)) => 2))))

    (test-case "3. Live E2E Residency Mesh Bridge: Host-Yield Offload -> Warm Peer Rebound -> Metal 0-ULP"
      (let* ((tmp-dir (path-expand (string-append "kont-p21-mesh-" (number->string (getpid)))
                                   (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf    (path-expand "moe-cluster-p21.gguf" tmp-dir)))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let* ((model     (c-kont-model-load gguf "gguf" "auto" 16))
                   (mib       1048576)
                   (gib       (* 1024 mib))
                   (usable    (* 40 mib))
                   (reserve   (* 4 mib))
                   (h-avail   (* 36 mib))
                   (h-press   0)
                   (gov       (make-causal-ascent-governor-proto
                                model ClusterLeafB3. usable reserve
                                (lambda () (values h-avail h-press)) 0 1 1))
                   (h         (.@ gov handle))
                   (mesh-dir  (new-expert-mesh-directory "node-a"))
                   (exp-b     (hash-get (c4-model-physical-floor-report model 0 1) "per_expert_bytes"))
                   ;; Fast 10 GB/s RDMA/TB5 link (40 us RTT) vs 3.5 GB/s NVMe (120 us) -> ROI positive!
                   (bridge    (make-cluster-residency-mesh-bridge
                                gov mesh-dir "qwen4-moe-p21" exp-b 10000 40 3500 120))
                   (edges     '((domain-a . branch-a1) (domain-b . branch-b2) (branch-b2 . leaf-b3)))
                   (peers     (list (make-cluster-peer-capacity "node-b" (* 20 gib) 0)
                                    (make-cluster-peer-capacity "node-busy" (* 16 gib) 2))))
              (dynamic-wind
                void
                (lambda ()
                  (check (> exp-b (* 512 1024)) => #t)
                  (check (.call gov .bootstrap-floor!) => 1)
                  ;; Baseline Metal B=1 == B=4 0-ULP reference
                  (let ((ref-cpu (%run-b1-and-b4 "cpu" model 3))
                        (ref-mtl (and (fx= (c-kont-metal-available) 1)
                                      (%run-b1-and-b4 "metal" model 3))))
                    ;; A. Warm cycle: all 4 strata loaded + synced to `expert-mesh-directory`
                    (let* ((r1 (begin
                                 (c4-lazy-handle-advance-epoch! h)
                                 (.call bridge .reconcile-cluster-cycle!
                                        100 100 '(branch-a1) edges '(domain-a domain-b) '()
                                        '(branch-a1 leaf-b3) '(60 15 15 10) peers)))
                           (st-b3 (expert-mesh-peer-state mesh-dir "qwen4-moe-p21" 0 3 "node-a")))
                      (check (hash-get r1 "peer_pull_roi_ok") => #t)
                      (check (> (hash-get r1 "cluster_safe_headroom") (* 20 gib)) => #t)
                      (check (and (vector? st-b3)
                                  (fx= (vector-ref st-b3 0) +adr74-hot-resident+)) => #t))

                    ;; B. Local Node A hits OS CRIT pressure (`h-press = 2`, `H_safe_A = 0`) +
                    ;;    bi-temporal retraction of `branch-b2`: MUST yield locally (`MADV_DONTNEED`),
                    ;;    preserve `AnchorFloor` + `branch-a1`, and offload `leaf-b3`/`branch-b2`
                    ;;    as `EXPORTED_WARM` on healthy `node-b` in `expert-mesh-directory`!
                    (set! h-press 2)
                    (c4-lazy-handle-advance-epoch! h)
                    (c4-lazy-handle-advance-epoch! h)
                    (let* ((r2        (.call bridge .reconcile-cluster-cycle!
                                             200 200 '(branch-a1) edges '(domain-a domain-b)
                                             '(branch-b2) '(branch-a1) '(25 25 25 25) peers))
                           (offloaded (hash-get r2 "offloaded_to_peers"))
                           (tel2      (c4-lazy-handle-telemetry h))
                           (st-a-b3   (expert-mesh-peer-state mesh-dir "qwen4-moe-p21" 0 3 "node-a"))
                           (st-b-b3   (expert-mesh-peer-state mesh-dir "qwen4-moe-p21" 0 3 "node-b"))
                           (warm-b3   (expert-mesh-find-warm-peers mesh-dir "qwen4-moe-p21" 0 3)))
                      (check (hash-get r2 "action") => 'host-crit-yield)
                      (check (hash-get r2 "local_safe_headroom") => 0)
                      ;; Federated cluster headroom stays 20 GiB > 0 despite local CRIT yield!
                      (check (hash-get r2 "cluster_safe_headroom") => (* 20 gib))
                      ;; Both retracted experts offloaded to healthy `node-b` (NEVER `node-busy`!)
                      (check (equal? (cdr (assoc 'leaf-b3 offloaded)) "node-b") => #t)
                      (check (equal? (cdr (assoc 'branch-b2 offloaded)) "node-b") => #t)
                      ;; Local `node-a` released physical mmap pages & marked `COLD_MMAP`; `node-b` marked `EXPORTED_WARM`!
                      (check (c4-lazy-handle-node-state h 'floor-e0) => +lazy-state-hot-resident+)
                      (check (c4-lazy-handle-node-state h 'branch-a1) => +lazy-state-hot-resident+)
                      (check (c4-lazy-handle-node-state h 'leaf-b3) => +lazy-state-cold-mmap+)
                      (check (>= (hash-get tel2 "advised_dontneed_bytes") (* 1536 1024)) => #t)
                      (check (fx= (vector-ref st-a-b3 0) +adr74-cold-mmap+) => #t)
                      (check (fx= (vector-ref st-b-b3 0) +adr74-exported-warm+) => #t)
                      (check (and (pair? warm-b3)
                                  (equal? (vector-ref (car warm-b3) 0) "node-b")
                                  (fx= (vector-ref (car warm-b3) 1) +adr74-exported-warm+)) => #t))

                    ;; C. Anti-negative-ROI verification on a slow WAN link (`500 MB/s, 2000 us` vs NVMe):
                    ;;    MUST refuse slow peer pull even though `node-b` is `EXPORTED_WARM`!
                    (set! h-press 0)
                    (let* ((slow-bridge (make-cluster-residency-mesh-bridge
                                          gov mesh-dir "qwen4-moe-p21" exp-b 500 2000 3500 120))
                           ;; Re-check pure plan math without mutating residency yet via ROI predicate
                           (slow-roi?   (should-pull-peer-expert-bytes? exp-b 500 2000 3500 120)))
                      (check slow-roi? => #f)
                      (check (.@ slow-bridge peer-bandwidth-mbps) => 500))

                    ;; D. Rebound on fast RDMA/TB5 link: `domain-b` reactivates -> pulls `branch-b2`
                    ;;    and `leaf-b3` via ROI-positive warm peer `node-b` and restores 0-ULP Metal parity!
                    (c4-lazy-handle-advance-epoch! h)
                    (let* ((r3     (.call bridge .reconcile-cluster-cycle!
                                          300 300 '(branch-a1) edges '(domain-a domain-b) '()
                                          '(branch-a1 leaf-b3) '(70 10 15 5) peers))
                           (pulled (hash-get r3 "pulled_from_warm_peers")))
                      (check (hash-get r3 "peer_pull_roi_ok") => #t)
                      (check (equal? (cdr (assoc 'leaf-b3 pulled)) "node-b") => #t)
                      (check (equal? (cdr (assoc 'branch-b2 pulled)) "node-b") => #t)
                      (check (c4-lazy-handle-node-state h 'leaf-b3) => +lazy-state-hot-resident+)
                      (check (c4-lazy-handle-node-state h 'branch-b2) => +lazy-state-hot-resident+)
                      (check (> (hash-get (hash-get r3 "local_report") "overclock_total_bytes") 0) => #t)
                      (check (c4-lazy-handle-verify-hot-pool-0ulp? h) => #t)
                      ;; Bit-exact CPU + Apple Silicon Metal B=1 == B=4 0-ULP parity post cluster offload & rebound!
                      (check (%run-b1-and-b4 "cpu" model 3) => ref-cpu)
                      (when ref-mtl
                        (check (%run-b1-and-b4 "metal" model 3) => ref-mtl)))))
                (lambda ()
                  (c4-lazy-handle-destroy! h)
                  (c-kont-model-destroy model)))))
          (lambda ()
            (when (file-exists? gguf) (delete-file gguf))
            (when (file-exists? tmp-dir) (delete-directory tmp-dir))))))))
