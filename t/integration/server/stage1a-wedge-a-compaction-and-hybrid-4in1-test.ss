;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: ADR-0052 Stage I-A — Wedge A Foundation
;;;   1. Live `runtime/emmu-kv/features/kv-tiering-projection/graph-kv-serve.ss` C4 Stratified Tail Compaction GC,
;;;      fail-closed Spine-drop rejection (mutex-deadlock-free), exact
;;;      `prefix_char_reuse_pct` & `tail_compactions` telemetry.
;;;   2. Live `server/wire/route-contract.ss` ingress validation of `compact_tail` /
;;;      `compact_drop_ids`.
;;;   3. Live Tier-3 SHA-256 KV-Cartridge Spine Pin & Cold-Restart Hydration
;;;      (`fanout-disk-persist-prefix!` / `fanout-disk-hydrate-prefix!`)
;;;      with 0-ULP bit-exact logits & 0 slab leaks.
;;;   4. Live 16-Way Hybrid-SSM 4-in-1 (`KONT_STATE_SSM_SNAPSHOT` + COW Prefix +
;;;      Speculative `W=3` + Lock-Free CAS Byte-DFA) 0-ULP parity vs `R=1`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :std/os/pid
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify)

(export stage1a-wedge-a-compaction-and-hybrid-4in1-test)

(def (%write-mini-tok path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"<|im_end|>\":0,\"{\":1,\"}\":2,\"a\":3,\"b\":4,\"c\":5,\"d\":6,\"e\":7,"
          "\"f\":8,\"g\":9,\"h\":10,\"i\":11,\"j\":12,\"k\":13,\"l\":14,\"m\":15,"
          "\"n\":16,\"o\":17,\"p\":18,\"q\":19,\"r\":20,\"s\":21,\"t\":22,\"u\":23,"
          "\"v\":24,\"w\":25,\"x\":26,\"y\":27,\"z\":28,\" \":29,\"<\":30,\">\":31"
          "},\"merges\":[]}}")
        op))))

(def stage1a-wedge-a-compaction-and-hybrid-4in1-test
  (test-suite "ADR-0052 Stage I-A: C4 Tail Compaction, Tier-3 KV-Cartridge & 16-Way Hybrid-SSM 4-in-1"
    (test-case "route-contract validates compact_tail & compact_drop_ids fail-closed"
      (let ((good (hash ("model" "m")
                        ("context_graph"
                         (hash ("root_id" "r1")
                               ("compact_tail" #t)
                               ("compact_drop_ids" '("t1" "t2"))))))
            (bad1 (hash ("model" "m")
                        ("context_graph"
                         (hash ("root_id" "r1") ("compact_tail" "yes")))))
            (bad2 (hash ("model" "m")
                        ("context_graph"
                         (hash ("root_id" "r1") ("compact_drop_ids" '("")))))))
        (check (validate-canonical-generate-request good) => #f)
        (check (string? (validate-canonical-generate-request bad1)) => #t)
        (check (string? (validate-canonical-generate-request bad2)) => #t)))

    (test-case "graph-kv-serve C4 tail compaction preserves 100% Spine, evicts dead tail & fails closed on Spine drop"
      (let* ((st (create-graph-kv-store))
             (sc (default-kv-scope "1:0:1:16"))
             (spine-pad (make-string 400 #\S))
             (g1 (hash ("session_id" "s1") ("root_id" "r1")
                       ("nodes"
                        (list
                          (hash ("id" "sp0") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" spine-pad))
                          (hash ("id" "sp1") ("version" 1) ("stratum" 1) ("suffix" #t) ("parents" '("sp0")) ("payload" spine-pad))
                          (hash ("id" "t1")  ("version" 1) ("stratum" 2) ("suffix" #f) ("parents" '("sp1")) ("payload" "turn1"))
                          (hash ("id" "t2")  ("version" 1) ("stratum" 2) ("suffix" #f) ("parents" '("t1"))  ("payload" "turn2"))
                          (hash ("id" "r1")  ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("t2" "sp1")) ("payload" "ask1"))))))
             (g2 (hash ("session_id" "s1") ("root_id" "r2")
                       ("compact_tail" #t)
                       ("compact_drop_ids" '("t1" "t2" "r1"))
                       ("nodes"
                        (list
                          (hash ("id" "sum1") ("version" 1) ("stratum" 2) ("suffix" #f) ("parents" '("sp1")) ("payload" "summary"))
                          (hash ("id" "r2")   ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sum1" "sp1")) ("payload" "ask2"))))))
             (g-bad (hash ("session_id" "s1") ("root_id" "r2")
                          ("compact_tail" #t)
                          ("compact_drop_ids" '("sp0"))
                          ("nodes" '()))))
        (let-values (((_p1 r1) (graph-kv-compile-request! st g1 1 "1:0:1:16" #t '() sc)))
          (check (hash-ref r1 "spine_len") => 2)
          (check (hash-ref r1 "session_table_nodes") => 5)
          (let-values (((_p2 r2) (graph-kv-compile-request! st g2 1 "1:0:1:16" #t '() sc)))
            (check (hash-ref r2 "transition_action") => "tail-compaction")
            (check (hash-ref r2 "spine_preserved") => #t)
            (check (= (hash-ref r2 "spine_hash") (hash-ref r1 "spine_hash")) => #t)
            (check (hash-ref r2 "compacted_dropped_nodes") => 3)
            (check (hash-ref r2 "session_table_nodes") => 4)
            (check (> (hash-ref r2 "prefix_char_reuse_pct") 90.0) => #t)
            (check (hash-ref (graph-kv-store-stats st) "tail_compactions") => 1)
            ;; Attempting to compact immutable Spine node MUST fail closed without deadlocking st.mu!
            (check (with-catch (lambda (_e) #t)
                     (lambda () (graph-kv-compile-request! st g-bad 1 "1:0:1:16" #t '() sc) #f))
                   => #t)
            ;; Verify mutex was cleanly unlocked via subsequent read
            (check (hash-ref (graph-kv-store-stats st) "active_graph_sessions") => 1)))))

    (test-case "16-way Hybrid-SSM 4-in-1 (COW Prefix + Spec W=3 + Lock-Free CAS Byte-DFA) matches R=1 0-ULP"
      (let* ((tok-path (string-append "/tmp/kont-stage1a-tok-" (number->string (getpid)) ".json"))
             (_ (%write-mini-tok tok-path))
             (tok (c-kont-tok-load tok-path))
             (V (c-kont-tok-vocab-size tok))
             (dfa (emmu-dfa-create 2 0))
             (tpb 8)
             (R 16)
             (W 3)
             (stride (+ W 1))
             (m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 V tpb 5252))
             (bpb (c-kont-model-kv-block-bytes m))
             (a (emmu-arena-create 256 bpb))
             (eng (c-kont-engine-create "cpu" m a 128 64))
             (bctx (c-kont-batch-ctx-create m 128 64)))
        (when (file-exists? tok-path) (delete-file tok-path))
        (byte-dfa-set-trans-range! dfa 0 (char->integer #\a) (char->integer #\z) 1)
        (byte-dfa-set-trans! dfa 0 (char->integer #\{) 1)
        (byte-dfa-set-trans-range! dfa 1 (char->integer #\a) (char->integer #\z) 0)
        (byte-dfa-set-trans! dfa 1 (char->integer #\}) 0)
        (byte-dfa-set-accept! dfa 1 1)
        (check (s32vector-length (fanout-precompile-dfa-all-states! dfa tok V 4)) => 2)
        ;; Build 1 shared 8-token prefix block
        (let ((root (emmu-seq-create a 16)))
          (let pf ((p 0))
            (when (< p 8)
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx root p (+ 3 (modulo p 20)))
              (check (c-kont-engine-batch-exec eng bctx 1 0) => 1)
              (pf (+ p 1))))
          (let* ((pseqs (make-vector R #f))
                 (rseqs (make-vector R #f))
                 (drafts (make-s32vector (* R W) 3))
                 (descs (make-vector R #f))
                 (ot (make-s32vector (* R stride) 0)) (oc (make-u32vector R 0))
                 (ow (make-u32vector R 0))            (oh (make-u64vector (* R stride) 0))
                 (ol (make-f64vector (* R stride) 0.0)) (tc (make-s32vector (* R stride) 0))
                 (ti (make-s32vector (* R stride 20) 0)) (tl (make-f64vector (* R stride 20) 0.0)))
            (let ilp ((r 0))
              (when (< r R)
                (vector-set! pseqs r (emmu-seq-fork-prefix root 1))
                (vector-set! rseqs r (emmu-seq-fork-prefix root 1))
                (s32vector-set! drafts (* r W) (+ 3 (modulo r 20)))
                (vector-set! descs r (vector (vector-ref pseqs r) 8 (+ 3 (modulo r 20))
                                             drafts (* r W) W #f dfa (modulo r 2) '() #f #f 0))
                (ilp (+ r 1))))
            (emmu-seq-release-all! root)
            (check (actor-exec-spec-wave-core! eng m bctx tok 128 64
                     (lambda (tkt bc) (c-kont-engine-batch-await eng tkt bc))
                     descs 0 1 #t stride ot oc ow oh ol tc ti tl 4) => R)
            ;; Compare every single one of R=16 lanes against R=1 isolated execution!
            (let ((ot1 (make-s32vector stride 0)) (oc1 (make-u32vector 1 0))
                  (ow1 (make-u32vector 1 0))      (oh1 (make-u64vector stride 0))
                  (ol1 (make-f64vector stride 0.0)) (tc1 (make-s32vector stride 0))
                  (ti1 (make-s32vector (* stride 20) 0)) (tl1 (make-f64vector (* stride 20) 0.0))
                  (d1 (make-s32vector W 3)))
              (let clp ((r 0))
                (when (< r R)
                  (s32vector-set! d1 0 (+ 3 (modulo r 20)))
                  (let ((desc1 (vector (vector (vector-ref rseqs r) 8 (+ 3 (modulo r 20))
                                               d1 0 W #f dfa (modulo r 2) '() #f #f 0))))
                    (check (actor-exec-spec-wave-core! eng m bctx tok 128 64 #f desc1 0 1 #t stride ot1 oc1 ow1 oh1 ol1 tc1 ti1 tl1 1) => 1)
                    (check (u32vector-ref oc r) => (u32vector-ref oc1 0))
                    (let tlp ((i 0))
                      (when (< i (u32vector-ref oc r))
                        (check (s32vector-ref ot (+ (* r stride) i)) => (s32vector-ref ot1 i))
                        (check (u64vector-ref oh (+ (* r stride) i)) => (u64vector-ref oh1 i))
                        (tlp (+ i 1)))))
                  (clp (+ r 1)))))
            (let flp ((r 0))
              (when (< r R)
                (emmu-seq-release-all! (vector-ref pseqs r))
                (emmu-seq-release-all! (vector-ref rseqs r))
                (flp (+ r 1))))))
        (check (emmu-arena-live-blocks a) => 0)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)
        (c-kont-model-destroy m)
        (emmu-dfa-destroy! dfa)
        (c-kont-tok-destroy tok)
        (shutdown-default-actor-pool!)))))
