;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 22 Integration Suite (`cluster-slab-transfer-and-gossip-test.ss`):
;;;   1. Decentralized `cluster-capacity-directory` Heartbeat Gossip & Fail-Closed
;;;      Stale-Peer Eviction (Lean 4 Theorem 19, CBMC-verified):
;;;      - Monotonic epoch acceptance rejects older out-of-order heartbeats.
;;;      - Fresh healthy peer retains full `H_safe`; stale (`now - ep > max_stale`)
;;;        and pressured (`vm_pressure > 0`) peers drop fail-closed to `0`.
;;;   2. Zero-Scheme-Copy Off-Heap `MAP_SHARED` Contiguous `(gate|up|down)` Expert
;;;      Slab Export/Import & Single-Bit Tamper Rejection (Lean 4 Theorem 20):
;;;      - Exports directly from C11 model mmap/Tier-1 into `shm-slab-ring` slot pointer.
;;;      - Single-bit flip in `MAP_SHARED` backing file is unconditionally caught and
;;;        rejected by hardware CRC32C-64 AND FNV-64 `Audit0ULP` (0 leaked SHM pins!).
;;;   3. Live 2-Node Encrypted mTLS `ensemble-actor-host` (`node-a` <-> `node-b`) +
;;;      Shared `MAP_SHARED` `shm-slab-ring` + Live `cluster-capacity-directory` +
;;;      Multi-MB Zero-Copy GGUF v3 MoE Model + Apple Silicon Metal `B=1 == B=4` 0-ULP:
;;;      - Node A hits OS CRIT yield -> pushes `leaf-b3`/`branch-b2` slabs into SHM,
;;;        delivers real encrypted mTLS Bit-30 `SHM_SLAB_DESC` + `EXPERT_HINT(EXPORTED_WARM)`
;;;        frames to Node B's live receiver actors, and reclaims local mmap via `MADV_DONTNEED`.
;;;      - Node A rebounds -> zero-Scheme-copy imports both slabs directly into 16 KiB-aligned
;;;        Tier-1 `oc_amx_pretrans` hot-expert pool (`rc == 2`, `0-ULP` verified, `0` SHM leaks!)
;;;        and preserves bit-exact Apple Metal `B=1 == B=4` 0-ULP parity!

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/test
        :std/actor
        :std/io
        :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/cluster-overclock-planner
        :tao3k/kontinuum/runtime/residency/cluster-capacity-gossip
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/directory
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/mesh-sync)

(export cluster-slab-transfer-and-gossip-test)

(def %p22-pass (string->utf8 "kont-p22-slab-gossip-pass"))

(.def (SlabFloorE0. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))

(.def (SlabBranchA1. @ SlabFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a1 0 1 "gguf:l0e1")))

(.def (SlabBranchB2. @ SlabFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b2 0 2 "gguf:l0e2")))

(.def (SlabLeafB3. @ [SlabBranchB2. SlabBranchA1.])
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
        (tensors '()) (seed 7777))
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

(def (%flip-file-byte! (path : :string) offset (mask : :fixnum))
  (let ((p (open-file [path: path direction: 'input-output create: #f truncate: #f])))
    (dynamic-wind void
      (lambda ()
        (input-port-byte-position p offset)
        (let ((b (read-u8 p)))
          (output-port-byte-position p offset)
          (write-u8 (fxxor (:- b :fixnum) mask) p)
          (force-output p)))
      (lambda () (close-port p)))))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %p22-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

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

(def cluster-slab-transfer-and-gossip-test
  (test-suite "Phase 22: Zero-Copy SHM Expert Slab Transfer & Decentralized Capacity Gossip"
    (test-case "1. Decentralized capacity heartbeat gossip & fail-closed stale-peer eviction"
      (let* ((gib (* 1024 1048576))
             (cap (new-cluster-capacity-directory "node-a")))
        ;; Peer B: healthy fresh heartbeat at epoch 10 (`H_safe = min(24, 20) = 20 GiB`)
        (check (cluster-capacity-update! cap "node-b" (* 28 gib) (* 4 gib) (* 26 gib) (* 6 gib) 0 10) => #t)
        ;; Stale out-of-order update for Peer B at epoch 9 MUST be rejected!
        (check (cluster-capacity-update! cap "node-b" (* 28 gib) (* 4 gib) (* 8 gib) (* 6 gib) 2 9) => #f)
        ;; Peer C: healthy at epoch 2, will go stale when `now = 12, max-stale = 5`!
        (check (cluster-capacity-update! cap "node-c" (* 28 gib) (* 4 gib) (* 26 gib) (* 6 gib) 0 2) => #t)
        ;; Peer D: fresh at epoch 11, but OS WARN pressure (`1`) -> effective safe headroom = `0`!
        (check (cluster-capacity-update! cap "node-d" (* 28 gib) (* 4 gib) (* 26 gib) (* 6 gib) 1 11) => #t)
        ;; Query fresh peers at `now = 12, max-stale = 5`:
        ;; `node-c` (age 10 > 5) MUST be excluded; `node-d` has effective safe headroom 0; `node-b` = 20 GiB!
        (let* ((fresh (cluster-capacity-fresh-peers cap 12 5))
               (stats (cluster-capacity-stats cap 12 5))
               (pb    (find (lambda (p) (equal? (cluster-peer-capacity-node-id p) "node-b")) fresh))
               (pc    (find (lambda (p) (equal? (cluster-peer-capacity-node-id p) "node-c")) fresh))
               (pd    (find (lambda (p) (equal? (cluster-peer-capacity-node-id p) "node-d")) fresh)))
          (check (not (not pb)) => #t)
          (check (cluster-peer-capacity-safe-headroom-bytes pb) => (* 20 gib))
          (check pc => #f)
          (check (not (not pd)) => #t)
          (check (cluster-peer-capacity-safe-headroom-bytes pd) => 0)
          (check (cdr (assq 'fresh-healthy-peers stats)) => 1)
          (check (cdr (assq 'stale-peers stats)) => 1)
          (check (cdr (assq 'effective-cluster-peer-headroom stats)) => (* 20 gib))
          (check (cdr (assq 'updates-stale stats)) => 1))))

    (test-case "2. Live 2-Node mTLS + Zero-Copy MAP_SHARED SHM Slab Offload, Tamper Reject & Metal 0-ULP"
      (let* ((tmp-dir  (path-expand (string-append "kont-p22-slab-" (number->string (getpid)))
                                    (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf     (path-expand "moe-p22.gguf" tmp-dir))
             (shm-path (path-expand "expert-slabs-p22.shm" tmp-dir))
             (expire   (+ (current-time-seconds) 3600))
             (rks      (make-memory-keystore %p22-pass))
             (rdid     (Keystore-generate-key! rks))
             (rcap     (open-capability-context ":memory:" rks)))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let-values (((_ak _ac a-did a-host) (%make-node-host rcap rdid expire))
                         ((_bk _bc b-did b-host) (%make-node-host rcap rdid expire)))
              (let* ((b-ah      (ensemble-host-actor-host b-host))
                     (b-addr    (ensemble-host-listen! b-host (InetAddress localhost4 0)))
                     (b-dir     (new-expert-mesh-directory "node-b"))
                     (hints-rx  (make-atomic-fxbox 0))
                     (slabs-rx  (make-atomic-fxbox 0))
                     (slabs-c   (make-completion 'p22-slabs-rx))
                     (warm-c    (make-completion 'p22-warm-rx))
                     (dir-rdy   (make-completion 'p22-dir-rdy))
                     (sink-rdy  (make-completion 'p22-sink-rdy))
                     (stop?     (make-atomic-fxbox 0))
                     ;; Live Node B Bit-30 receiver actors (`expert-mesh-directory` + `expert-slab-sink`)
                     (dir-th
                      (spawn/name 'p22-mesh-dir
                        (lambda ()
                          (parameterize ((current-actor-host b-ah))
                            (ActorHost-register! b-ah "expert-mesh-directory")
                            (completion-try-post! dir-rdy #t)
                            (let lp ()
                              (when (fx= (atomic-fxbox-ref stop? (memory-order acquire)) 0)
                                (let ((msg (thread-receive 0.05 #f)))
                                  (when (and msg (fast-rpc-message? msg)
                                             (fx= (fast-rpc-opcode msg) +frpc-op-expert-hint+))
                                    (let ((pl (fast-rpc-payload msg)))
                                      (expert-mesh-apply-hint! b-dir pl)
                                      (atomic-fxbox-fetch-add! hints-rx 1 (memory-order relaxed))
                                      (when (fx= (vector-ref pl 3) +adr74-exported-warm+)
                                        (completion-try-post! warm-c #t))))
                                  (lp))))))))
                     (sink-th
                      (spawn/name 'p22-slab-sink
                        (lambda ()
                          (parameterize ((current-actor-host b-ah))
                            (ActorHost-register! b-ah "expert-slab-sink")
                            (completion-try-post! sink-rdy #t)
                            (let lp ()
                              (when (fx= (atomic-fxbox-ref stop? (memory-order acquire)) 0)
                                (let ((msg (thread-receive 0.05 #f)))
                                  (when (and msg (fast-rpc-message? msg)
                                             (fx= (fast-rpc-opcode msg) +frpc-op-shm-slab-desc+))
                                    (let ((n (fx+ 1 (atomic-fxbox-fetch-add! slabs-rx 1 (memory-order relaxed)))))
                                      (when (fx>= n 2)
                                        (completion-try-post! slabs-c #t))))
                                  (lp))))))))
                     (_r1       (completion-wait! dir-rdy))
                     (_r2       (completion-wait! sink-rdy))
                     ;; Connect Node A -> Node B over real encrypted mTLS!
                     (_conn     (ensemble-host-connect! a-host b-did (list b-addr)))
                     (model     (c-kont-model-load gguf "gguf" "auto" 16))
                     (mib       1048576)
                     (gib       (* 1024 mib))
                     (usable    (* 40 mib))
                     (reserve   (* 4 mib))
                     (h-avail   (* 36 mib))
                     (h-press   0)
                     (gov       (make-causal-ascent-governor-proto
                                  model SlabLeafB3. usable reserve
                                  (lambda () (values h-avail h-press)) 0 1 1))
                     (h         (.@ gov handle))
                     (exp-b     (c4-lazy-handle-expert-slab-bytes h 'leaf-b3))
                     (ring      (open-shm-slab-ring! shm-path region-id: 22 n-slots: 8
                                                     slot-bytes: (max (* 2 mib) exp-b) create?: #t))
                     (a-dir     (new-expert-mesh-directory "node-a"))
                     (cap-dir   (new-cluster-capacity-directory "node-a"))
                     (bridge    (make-cluster-residency-mesh-bridge
                                  gov a-dir "qwen4-p22" exp-b 10000 40 3500 120
                                  a-host (list b-did) cap-dir ring 5))
                     (edges     '((domain-a . branch-a1) (domain-b . branch-b2) (branch-b2 . leaf-b3))))
                (dynamic-wind
                  void
                  (lambda ()
                    (check (> exp-b (* 512 1024)) => #t)
                    (check (.call gov .bootstrap-floor!) => 1)
                    (let ((ref-cpu (%run-b1-and-b4 "cpu" model 3))
                          (ref-mtl (and (fx= (c-kont-metal-available) 1)
                                        (%run-b1-and-b4 "metal" model 3))))
                      ;; Populate decentralized capacity gossip: Node B fresh (ep 10), Node C stale (ep 1)!
                      (cluster-capacity-update! cap-dir "node-b" (* 28 gib) (* 4 gib) (* 26 gib) (* 6 gib) 0 10)
                      (cluster-capacity-update! cap-dir "node-stale" (* 28 gib) (* 4 gib) (* 26 gib) (* 6 gib) 0 1)

                      ;; A. Warm cycle using automatic `capacity-dir` lookup (`peer-capacities = #f`, `now = 10`):
                      (c4-lazy-handle-advance-epoch! h)
                      (let ((r1 (.call bridge .reconcile-cluster-cycle!
                                       100 100 '(branch-a1) edges '(domain-a domain-b) '()
                                       '(branch-a1 leaf-b3) '(60 15 15 10) #f +lazy-no-parked-epoch+ 10)))
                        (check (hash-get r1 "healthy_peer_count") => 1)
                        (check (> (hash-get r1 "cluster_safe_headroom") (* 20 gib)) => #t))

                      ;; B. Single-bit tamper rejection test on off-heap `MAP_SHARED` SHM slab (Lean Thm 20)!
                      (let ((pushed (.call bridge .push-expert-slab-shm! 'branch-a1)))
                        (check (vector? pushed) => #t)
                        (let* ((desc  (vector-ref pushed 0))
                               (fnv64 (vector-ref pushed 2))
                               (sl    (shm-desc-slot-idx desc))
                               (foff  (shm-ring-slot-file-offset ring sl)))
                          ;; Flip 1 bit directly in the `MAP_SHARED` file backing the SHM slot!
                          (%flip-file-byte! shm-path (+ foff 64) 1)
                          ;; MUST be rejected (`rc == 0`) by hardware CRC32C-64 / FNV-64 Audit0ULP!
                          (check (.call bridge .pull-expert-slab-shm! 'branch-a1 desc fnv64 #t) => 0)
                          ;; Zero leaked pins on rejected tamper!
                          (check (cdr (assq 'total-pins (shm-ring-stats ring))) => 0)))

                      ;; C. Local Node A hits OS CRIT yield (`h-press = 2`, `H_safe_A = 0`) + retraction:
                      ;;    - Stages `leaf-b3` & `branch-b2` slabs into `MAP_SHARED` SHM (zero Scheme copy!)
                      ;;    - Sends real encrypted mTLS Bit-30 `SHM_SLAB_DESC` + `EXPERT_HINT(EXPORTED_WARM)`
                      ;;      frames to live Node B!
                      ;;    - Reclaims local 3-segment mmap via `MADV_DONTNEED` (`AnchorFloor` intact)!
                      (set! h-press 2)
                      (c4-lazy-handle-advance-epoch! h)
                      (c4-lazy-handle-advance-epoch! h)
                      (let* ((r2         (.call bridge .reconcile-cluster-cycle!
                                                200 200 '(branch-a1) edges '(domain-a domain-b)
                                                '(branch-b2) '(branch-a1) '(25 25 25 25)
                                                #f +lazy-no-parked-epoch+ 12))
                             (shm-pushed (hash-get r2 "shm_slabs_pushed"))
                             (tel2       (c4-lazy-handle-telemetry h)))
                        (check (hash-get r2 "action") => 'host-crit-yield)
                        (check (hash-get r2 "local_safe_headroom") => 0)
                        (check (hash-get r2 "cluster_safe_headroom") => (* 20 gib))
                        (check (cdr (assoc 'leaf-b3 shm-pushed)) => exp-b)
                        (check (cdr (assoc 'branch-b2 shm-pushed)) => exp-b)
                        (check (>= (hash-get tel2 "advised_dontneed_bytes") (* 1536 1024)) => #t)
                        ;; Wait for live Node B mTLS receiver actors to absorb BOTH `EXPERT_HINT` & `SHM_SLAB_DESC`!
                        (check (completion-wait! warm-c) => #t)
                        (check (completion-wait! slabs-c) => #t)
                        (check (>= (atomic-fxbox-ref hints-rx (memory-order acquire)) 2) => #t)
                        (check (>= (atomic-fxbox-ref slabs-rx (memory-order acquire)) 2) => #t)
                        ;; Node B's remote `expert-mesh-directory` now reflects `EXPORTED_WARM`!
                        (let ((b-st (expert-mesh-peer-state b-dir "qwen4-p22" 0 3 "node-b")))
                          (check (and (vector? b-st)
                                      (fx= (vector-ref b-st 0) +adr74-exported-warm+)) => #t)))

                      ;; D. Rebound (`h-press = 0`, `now = 14`): zero-Scheme-copy import directly from
                      ;;    `MAP_SHARED` SHM into 16 KiB-aligned Tier-1 `oc_amx_pretrans` hot-expert pool!
                      (set! h-press 0)
                      (c4-lazy-handle-advance-epoch! h)
                      (let* ((r3       (.call bridge .reconcile-cluster-cycle!
                                              300 300 '(branch-a1) edges '(domain-a domain-b) '()
                                              '(branch-a1 leaf-b3) '(70 10 15 5)
                                              #f +lazy-no-parked-epoch+ 14))
                             (imported (hash-get r3 "shm_slabs_imported")))
                        ;; Both `leaf-b3` and `branch-b2` promoted directly into Tier-1 AMX hot pool (`rc == 2`)!
                        (check (cdr (assoc 'leaf-b3 imported)) => 2)
                        (check (cdr (assoc 'branch-b2 imported)) => 2)
                        (check (c4-lazy-handle-in-hot-pool? h 'leaf-b3) => #t)
                        (check (c4-lazy-handle-in-hot-pool? h 'branch-b2) => #t)
                        (check (c4-lazy-handle-verify-hot-pool-0ulp? h) => #t)
                        ;; Zero leaked SHM pins & all consumed slots cleanly recycled!
                        (check (cdr (assq 'total-pins (shm-ring-stats ring))) => 0)
                        (check (cdr (assq 'active-sealed (shm-ring-stats ring))) => 0)
                        ;; Bit-exact CPU + Apple Silicon Metal B=1 == B=4 0-ULP parity!
                        (check (%run-b1-and-b4 "cpu" model 3) => ref-cpu)
                        (when ref-mtl
                          (check (%run-b1-and-b4 "metal" model 3) => ref-mtl)))))
                  (lambda ()
                    (atomic-fxbox-set! stop? 1 (memory-order release))
                    (with-catch void (lambda () (thread-join! dir-th)))
                    (with-catch void (lambda () (thread-join! sink-th)))
                    (close-shm-slab-ring! ring unlink?: #t)
                    (c4-lazy-handle-destroy! h)
                    (c-kont-model-destroy model)
                    (ensemble-host-close! a-host)
                    (ensemble-host-close! b-host))))))
          (lambda ()
            (when (file-exists? shm-path) (delete-file shm-path))
            (when (file-exists? gguf) (delete-file gguf))
            (when (file-exists? tmp-dir) (delete-directory tmp-dir))))))))
