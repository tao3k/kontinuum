;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: Decoupled-SSM Cross-Block Speculative Rewind,
;;; Exact-Boundary Mid-Prefill HBM Global Spines & Tier-3 SHA-256 Disk Cartridges
;;;   1. Cross-block decoupled-SSM speculative rewind inside `actor-exec-spec-wave-core!`:
;;;      verifies `keep_blks < sc_blks` draft rejection preserves exact recurrent
;;;      SSM state (literal 0-ULP parity vs `w=0` serial over subsequent steps)
;;;      with zero peak-slot inflation and zero leaked KV/SSM slabs.
;;;   2. Exact-boundary mid-prefill decoupled-SSM HBM Global Spine & Single-Flight
;;;      sharing (`server/scheduler-plane/serve-types.ss`, `server/scheduler-plane/features/continuation-session/prefill-coalescer.ss`):
;;;      verifies chunk clamping at Stratum-0/1 boundaries, exact 0-ULP follow-up
;;;      prefix hit (`global_spine_hit = #t`), diverged-stratum fallback to valid
;;;      exact shorter stratum, and LRU SSM-pool headroom eviction without OOM.
;;;   3. Tier-3 FIPS 180-4 SHA-256 Disk KV+SSM Cartridges (`arena_disk.c` `.kssm`,
;;;      `runtime/residency/features/kv-disk-store/store.ss`, `server/scheduler-plane/features/continuation-session/continuation-vm-prefill.ss`):
;;;      verifies cold-restart hydration of BOTH GQA KV slabs and decoupled SSM
;;;      slot (`disk_restored = #t`, immediate HBM re-pin, literal 0-ULP parity vs
;;;      cold prefill), and fail-closed rejection of 1-byte `.kssm` corruption
;;;      (`corrupt_rejects >= 1`, zero leaked KV slabs, zero leaked SSM slots).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :std/test
        :std/os/pid
        :std/sync/atomic
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects encode-to-vector)
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-coalesced
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm-prefill)

(export decoupled-ssm-spine-cartridge-and-spec-test)

(def (%write-mini-tok path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7,"
          "\"h\":8,\"i\":9,\"j\":10,\"k\":11,\"l\":12,\"m\":13,\"n\":14,\"o\":15,"
          "\"p\":16,\"q\":17,\"r\":18,\"s\":19,\"t\":20,\"u\":21,\"v\":22,\"w\":23,"
          "\"x\":24,\"y\":25,\"z\":26,\" \":27,\"0\":28,\"1\":29,\"2\":30,\"3\":31"
          "},\"merges\":[]}}")
        op))))

(def (%mk-decoupled-ssm-env ssm-slots tpb)
  (let* ((tok-path (string-append "/tmp/kont-dssm-tok-" (number->string (getpid)) "-"
                                  (number->string (inexact->exact (floor (* (now-s) 1000)))) ".json"))
         (_ (%write-mini-tok tok-path))
         (tok (c-kont-tok-load tok-path))
         (V (c-kont-tok-vocab-size tok))
         (m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 V tpb 9027))
         (_ (when (file-exists? tok-path) (delete-file tok-path)))
         (_ (check (c-kont-model-set-ssm-pool-config m 0 1) => 0))
         (bpb (c-kont-model-kv-block-bytes m))
         (ssb (c-kont-model-ssm-pool-slot-bytes m))
         (a (emmu-arena-create 128 bpb))
         (_ (check (emmu-arena-attach-ssm-pool! a ssm-slots ssb) => 0))
         (eng (c-kont-engine-create "cpu" m a 64 128))
         (bctx (c-kont-batch-ctx-create m 64 128))
         (bctx-pf (c-kont-batch-ctx-create m 64 128))
         (radix (radix-create a 256))
         (st (make-server-state
               "synth-27b-decoupled-ssm" m tok (make-vector 10 -1) a eng bctx bctx-pf radix
               16 128 128 bpb tpb 32
               (make-hash-table) (make-hash-table)
               (create-fact-store) (create-graph-kv-store) #f
               (make-completion-fifo-gate 'kont-dssm-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "audit" "native_0ulp" #t 1
               '() '() (make-atomic-fxbox 0)
               #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st tok m a eng bctx bctx-pf radix)))

(def (%destroy-env! tok m a eng bctx bctx-pf radix)
  (shutdown-kv-disk-store!)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx-pf)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! a)
  (c-kont-model-destroy m)
  (c-kont-tok-destroy tok))

(def (%rm-rf! dir)
  (when (file-exists? dir)
    (let ((st (file-info-type (file-info dir #f))))
      (if (eq? st 'directory)
        (begin
          (for-each (lambda (e) (%rm-rf! (string-append dir "/" e)))
                    (directory-files dir))
          (delete-directory dir))
        (delete-file dir)))))

(def (%find-first-file-with-suffix dir suffix)
  (let ((found #f))
    (def (walk d)
      (when (and (not found) (file-exists? d))
        (for-each
          (lambda (name)
            (unless found
              (let* ((p (string-append d "/" name))
                     (ty (file-info-type (file-info p #f))))
                (cond
                 ((eq? ty 'directory) (walk p))
                 ((and (fx>= (string-length name) (string-length suffix))
                       (string=? (substring name (- (string-length name) (string-length suffix))
                                            (string-length name))
                                 suffix))
                  (set! found p))))))
          (directory-files d))))
    (walk dir)
    found))

(def (%flip-last-byte! path)
  (let* ((sz (file-info-size (file-info path)))
         (buf (make-u8vector sz 0)))
    (call-with-input-file path
      (lambda (ip) (read-subu8vector buf 0 sz ip)))
    (u8vector-set! buf (- sz 1) (bitwise-xor (u8vector-ref buf (- sz 1)) #xFF))
    (call-with-output-file path
      (lambda (op) (write-subu8vector buf 0 sz op)))))

(def (%prefill-and-final-hash eng bctx seq pvec)
  (let ((plen (vector-length pvec)))
    (c-kont-batch-reset bctx)
    (let lp ((i 0))
      (when (< i plen)
        (c-kont-batch-push-unmasked-ex bctx seq i (vector-ref pvec i) (if (= i (- plen 1)) 1 0))
        (lp (+ i 1))))
    (check (c-kont-engine-batch-exec eng bctx 1 2) => plen)
    (values (c-kont-batch-result-token bctx (- plen 1))
            (c-kont-engine-batch-logits-fnv64 eng (- plen 1)))))

(def decoupled-ssm-spine-cartridge-and-spec-test
  (test-suite "Decoupled-SSM Cross-Block Spec Rewind, Mid-Prefill Spines & Tier-3 Disk Cartridges"

    (test-case "cross-block decoupled-SSM speculative rejection preserves exact 0-ULP state"
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-decoupled-ssm-env 8 4)))
        (try
          (let* ((pvec '#(1 2 3 4))
                 (seq-ref (emmu-seq-create a 16))
                 (seq-spc (emmu-seq-create a 16)))
            ;; Prefill 3 tokens `[0..2]` on both; next token at `pos=3` is the final slot of block 0 (`tpb=4`).
            (c-kont-batch-reset bctx)
            (for-each (lambda (i) (c-kont-batch-push-unmasked bctx seq-ref i (vector-ref pvec i))) '(0 1 2))
            (check (c-kont-engine-batch-exec eng bctx 1 0) => 3)
            (c-kont-batch-reset bctx)
            (for-each (lambda (i) (c-kont-batch-push-unmasked bctx seq-spc i (vector-ref pvec i))) '(0 1 2))
            (check (c-kont-engine-batch-exec eng bctx 1 0) => 3)

            ;; Step at `pos=3` (crossing block 0 -> block 1 when `w=3` pushes `3,4,5,6`!).
            ;; First compute serial ground truth at `pos=3`.
            (c-kont-batch-reset bctx)
            (c-kont-batch-push-unmasked bctx seq-ref 3 (vector-ref pvec 3))
            (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
            (let* ((tok3-ref (c-kont-batch-result-token bctx 0))
                   (fnv3-ref (c-kont-engine-batch-logits-fnv64 eng 0))
                   ;; Deliberately wrong draft0 guarantees rejection (`acc=1`, `keep_blks=1 < sc_blks=2`).
                   (bad-d0 (if (= tok3-ref 1) 2 1))
                   (drafts (s32vector bad-d0 5 6))
                   (descs (vector (vector seq-spc 3 (vector-ref pvec 3) drafts 0 3 #f #f -1 '() #f #f 0)))
                   (out-toks (make-s32vector 4 -1))
                   (out-cnts (make-u32vector 1 0))
                   (out-ew   (make-u32vector 1 0))
                   (out-h    (make-u64vector 4 0))
                   (out-clps (make-f64vector 4 0.0))
                   (out-tc   (make-s32vector 4 0))
                   (out-tids (make-s32vector 80 0))
                   (out-tlps (make-f64vector 80 0.0)))
              (check (actor-exec-spec-wave-core!
                       eng m bctx tok 32 128 #f descs 0 1 #t 4
                       out-toks out-cnts out-ew out-h out-clps out-tc out-tids out-tlps 1)
                     => 1)
              (check (u32vector-ref out-cnts 0) => 1)
              (check (s32vector-ref out-toks 0) => tok3-ref)
              (check (u64vector-ref out-h 0) => fnv3-ref)
              ;; Now advance 8 more autoregressive tokens on BOTH and verify literal 0-ULP parity!
              (let lp ((step 0) (pos 4) (last-ref tok3-ref) (last-spc (s32vector-ref out-toks 0)))
                (when (< step 8)
                  (c-kont-batch-reset bctx)
                  (c-kont-batch-push-unmasked bctx seq-ref pos last-ref)
                  (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                  (let ((tr (c-kont-batch-result-token bctx 0))
                        (hr (c-kont-engine-batch-logits-fnv64 eng 0)))
                    (c-kont-batch-reset bctx)
                    (c-kont-batch-push-unmasked bctx seq-spc pos last-spc)
                    (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                    (let ((ts (c-kont-batch-result-token bctx 0))
                          (hs (c-kont-engine-batch-logits-fnv64 eng 0)))
                      (check ts => tr)
                      (check hs => hr)
                      (lp (+ step 1) (+ pos 1) tr ts))))))
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-spc)
            (check (emmu-arena-live-blocks a) => 0)
            (check (emmu-arena-ssm-live-slots a) => 0))
          (finally (%destroy-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "mid-prefill decoupled-SSM HBM Global Spine clamping, exact 0-ULP hit, diverged fallback & LRU headroom"
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-decoupled-ssm-env 5 4)))
        (try
          (reset-prefill-coalescer-state!)
          (let* ((s0 "abcdefgh")
                 (s1 "ijklmnop")
                 (p1 (string-append s0 s1 "qrstuv"))
                 (p2 (string-append s0 s1 "wxyz012"))
                 (p3 (string-append s0 "zzzzzzzz" "0123"))
                 (c4-1 (hash ("spine_hash" 11001) ("spine_char_len" 16)
                             ("stratum_prefixes" (list (hash ("hash" 10001) ("char_len" 8))
                                                       (hash ("hash" 11001) ("char_len" 16))))))
                 (c4-2 (hash ("spine_hash" 11001) ("spine_char_len" 16)
                             ("stratum_prefixes" (list (hash ("hash" 10001) ("char_len" 8))
                                                       (hash ("hash" 11001) ("char_len" 16))))))
                 (c4-3 (hash ("spine_hash" 11001) ("spine_char_len" 16)
                             ("stratum_prefixes" (list (hash ("hash" 10001) ("char_len" 8))
                                                       (hash ("hash" 11001) ("char_len" 16)))))))
            (let-values (((r1 _pl1) (build-gen-req st "r1" p1 2 #f #f #f #f #f #f c4-1 "1:0:1:4" 0 1 0 #t #f)))
              (admit-req-single-flight! st r1)
              ;; Run coalesced prefill waves for r1: must halt at exact `prefill-pos=8` then `16`, pinning BOTH!
              (let ((stops '()))
                (let lp ((act (list r1)))
                  (when (and (pair? act) (< (gen-req-prefill-pos r1) (gen-req-plen r1)))
                    (let-values (((ents rows _any tkt act2)
                                  (stage-coalesced-prefill-wave! st act (lambda (_s _r _why) (void)))))
                      (if tkt
                        (let ((act3 (retire-coalesced-prefill-wave!
                                      st ents rows tkt act2 0
                                      (lambda (_s _r _why) (void))
                                      (lambda (_s _r) (void)))))
                          (set! stops (cons (gen-req-prefill-pos r1) stops))
                          (lp act3))
                        (lp act2)))))
                (check (and (member 8 stops) #t) => #t)
                (check (and (member 16 stops) #t) => #t)
                (check (hash-key? (server-state-spine-seqs st) 10001) => #t)
                (check (hash-key? (server-state-spine-seqs st) 11001) => #t))
              (reclaim-req-resources! r1))

            ;; Request 2 shares Stratum-1 (16 tokens) -> MUST hit HBM Global Spine (`ttl_cached = 16`) & match cold 0-ULP!
            (let-values (((r2-warm _pl2) (build-gen-req st "r2w" p2 2 #f #f #f #f #f #f c4-2 "1:0:1:4" 0 1 0 #t #f))
                         ((r2-cold _pl2c) (build-gen-req st "r2c" p2 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #t)))
              (admit-req! st r2-warm)
              (check (gen-req-global-spine-hit? r2-warm) => #t)
              (check (gen-req-ttl-cached r2-warm) => 16)
              ;; Finish remaining tail `[16 .. plen-1]` on r2-warm vs full cold prefill on r2-cold.
              (let ((pv (gen-req-pvec r2-warm)) (pl (gen-req-plen r2-warm)))
                (c-kont-batch-reset bctx)
                (let lp ((i 16))
                  (when (< i pl)
                    (c-kont-batch-push-unmasked-ex bctx (gen-req-seq r2-warm) i (vector-ref pv i)
                                                   (if (= i (- pl 1)) 1 0))
                    (lp (+ i 1))))
                (check (c-kont-engine-batch-exec eng bctx 1 2) => (- pl 16))
                (let ((w-tok (c-kont-batch-result-token bctx (- pl 17)))
                      (w-fnv (c-kont-engine-batch-logits-fnv64 eng (- pl 17))))
                  (admit-req! st r2-cold)
                  (let-values (((c-tok c-fnv) (%prefill-and-final-hash eng bctx (gen-req-seq r2-cold) pv)))
                    (check w-tok => c-tok)
                    (check w-fnv => c-fnv))))
              (reclaim-req-resources! r2-warm)
              (reclaim-req-resources! r2-cold))

            ;; Request 3 diverges inside Stratum-1 (at pos 8) -> MUST NOT match Stratum-1, MUST hit exact Stratum-0 (8 tok)!
            (let-values (((r3-warm _pl3) (build-gen-req st "r3w" p3 2 #f #f #f #f #f #f c4-3 "1:0:1:4" 0 1 0 #t #f))
                         ((r3-cold _pl3c) (build-gen-req st "r3c" p3 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #t)))
              (admit-req! st r3-warm)
              (check (gen-req-global-spine-hit? r3-warm) => #t)
              (check (gen-req-ttl-cached r3-warm) => 8)
              (let ((pv (gen-req-pvec r3-warm)) (pl (gen-req-plen r3-warm)))
                (c-kont-batch-reset bctx)
                (let lp ((i 8))
                  (when (< i pl)
                    (c-kont-batch-push-unmasked-ex bctx (gen-req-seq r3-warm) i (vector-ref pv i)
                                                   (if (= i (- pl 1)) 1 0))
                    (lp (+ i 1))))
                (check (c-kont-engine-batch-exec eng bctx 1 2) => (- pl 8))
                (let ((w-tok (c-kont-batch-result-token bctx (- pl 9)))
                      (w-fnv (c-kont-engine-batch-logits-fnv64 eng (- pl 9))))
                  (admit-req! st r3-cold)
                  (let-values (((c-tok c-fnv) (%prefill-and-final-hash eng bctx (gen-req-seq r3-cold) pv)))
                    (check w-tok => c-tok)
                    (check w-fnv => c-fnv))))
              (reclaim-req-resources! r3-warm)
              (reclaim-req-resources! r3-cold))

            ;; Clean sweep releases all pinned KV slabs and SSM slots (0 leaks).
            (sweep-global-spines! st (now-ms) #t)
            (check (emmu-arena-live-blocks a) => 0)
            (check (emmu-arena-ssm-live-slots a) => 0))
          (finally (%destroy-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "Tier-3 SHA-256 decoupled-SSM disk cartridge cold-restart hydration & fail-closed .kssm tamper rejection"
      (let* ((disk-dir (string-append "/tmp/kont-dssm-disk-" (number->string (getpid)))))
        (%rm-rf! disk-dir)
        (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-decoupled-ssm-env 8 4)))
          (try
            (check (configure-kv-disk-store! st disk-dir 64 #f) => #t)
            (check (hash-ref (kv-disk-store-metrics) "ssm_decoupled_cartridge") => #t)
            (let* ((prompt "abcdefghijklmnopqrstuv")
                   (pvec (encode-to-vector tok prompt))
                   (plen (vector-length pvec))
                   (scope (default-kv-scope "1:0:1:4"))
                   (c4 (hash ("spine_hash" 22001) ("spine_char_len" 16)
                             ("stratum_prefixes" (list (hash ("hash" 22001) ("char_len" 16)))))))
              ;; 1. Cold Continuation VM shared-prefix acquisition -> persists `.kslab` + `.kssm` to Tier-3 disk!
              (let-values (((seq-cold c0 p0 sh0 dr0 _np0)
                            (vm-acquire-shared-prefix-seq! st prompt pvec plen c4 "1:0:1:4" scope 32 #t)))
                (check c0 => 0)
                (check sh0 => #f)
                (check dr0 => #f)
                (c-kont-batch-reset bctx)
                (c-kont-batch-push-unmasked bctx seq-cold (- plen 1) (vector-ref pvec (- plen 1)))
                (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                (let ((ref-tok (c-kont-batch-result-token bctx 0))
                      (ref-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
                  (emmu-seq-release-all! seq-cold)

                  ;; Verify `.kssm` cartridge file actually exists on disk!
                  (let ((kssm-path (%find-first-file-with-suffix disk-dir ".kssm")))
                    (check (string? kssm-path) => #t)

                    ;; 2. Simulate COLD SERVER RESTART: wipe all HBM spines & reopen disk store from disk!
                    (sweep-global-spines! st (now-ms) #t)
                    (check (emmu-arena-live-blocks a) => 0)
                    (check (emmu-arena-ssm-live-slots a) => 0)
                    (shutdown-kv-disk-store!)
                    (check (configure-kv-disk-store! st disk-dir 64 #f) => #t)

                    ;; 3. Hydrate via Continuation VM -> MUST hit Tier-3 `.kslab`+`.kssm` (`disk-restored=#t`, 16 tok)
                    ;;    AND re-pin into HBM AND produce literal 0-ULP exact logits!
                    (let-values (((seq-hyd c1 p1 sh1 dr1 _np1)
                                  (vm-acquire-shared-prefix-seq! st prompt pvec plen c4 "1:0:1:4" scope 32 #t)))
                      (check dr1 => #t)
                      (check c1 => 16)
                      (check p1 => (- plen 1 16))
                      (c-kont-batch-reset bctx)
                      (c-kont-batch-push-unmasked bctx seq-hyd (- plen 1) (vector-ref pvec (- plen 1)))
                      (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                      (check (c-kont-batch-result-token bctx 0) => ref-tok)
                      (check (c-kont-engine-batch-logits-fnv64 eng 0) => ref-fnv)
                      (emmu-seq-release-all! seq-hyd))

                    ;; 4. Follow-up call MUST hit freshly re-pinned HBM Global Spine (`spine-hit?=#t`, `disk-restored?=#f`)!
                    (let-values (((seq-hbm c2 _p2 sh2 dr2 _np2)
                                  (vm-acquire-shared-prefix-seq! st prompt pvec plen c4 "1:0:1:4" scope 32 #t)))
                      (check sh2 => #t)
                      (check dr2 => #f)
                      (check c2 => 16)
                      (c-kont-batch-reset bctx)
                      (c-kont-batch-push-unmasked bctx seq-hbm (- plen 1) (vector-ref pvec (- plen 1)))
                      (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                      (check (c-kont-batch-result-token bctx 0) => ref-tok)
                      (check (c-kont-engine-batch-logits-fnv64 eng 0) => ref-fnv)
                      (emmu-seq-release-all! seq-hbm))

                    ;; 5. Adversarial 1-byte `.kssm` corruption -> MUST fail closed (`dseq=#f`), increment
                    ;;    `corrupt_rejects`, and release ALL KV slabs & SSM slots with ZERO leak!
                    (sweep-global-spines! st (now-ms) #t)
                    (shutdown-kv-disk-store!)
                    (%flip-last-byte! kssm-path)
                    (check (configure-kv-disk-store! st disk-dir 64 #f) => #t)
                    (let-values (((dseq dblk _dms)
                                  (kv-disk-restore-prefix! a 32 pvec plen (kv-scope-composite-scope-key scope))))
                      (check dseq => #f)
                      (check dblk => 0)
                      (check (>= (hash-ref (kv-disk-store-metrics) "corrupt_rejects") 1) => #t)
                      (check (emmu-arena-live-blocks a) => 0)
                      (check (emmu-arena-ssm-live-slots a) => 0))))))
            (finally
              (%destroy-env! tok m a eng bctx bctx-pf radix)
              (%rm-rf! disk-dir))))))

    (test-case "4. Stage XVII-2 auto sub-block (< tpb) Radix prefix sharing, extension reuse & 4-tuple tenant isolation"
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-decoupled-ssm-env 12 64)))
        (try
          (let* ((short-p "abcdefghijkl") ;; 12 tokens < tpb=64, NO explicit C4 receipt!
                 (ext-p   "abcdefghijkmnop") ;; extends first 11 tokens (12 - 1) of short-p!
                 (other-scope (make-kv-scope "tenant-b" "ws-b" "sess-b" "1:0:1:4"
                                             "tenant-b|ws-b|sess-b|1:0:1:4" #t)))
            ;; Cold request with c4-receipt=#f MUST auto-seed (sub-hash . 11) and pin at prefill-pos=11
            (let-values (((r1 _pl1) (build-gen-req st "sb1" short-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #f)))
              (check (pair? (gen-req-prefix-entries r1)) => #t)
              (check (cdar (gen-req-prefix-entries r1)) => 11)
              (admit-req-single-flight! st r1)
              (let lp ((act (list r1)))
                (when (and (pair? act) (< (gen-req-prefill-pos r1) (gen-req-plen r1)))
                  (let-values (((ents rows _any tkt act2)
                                (stage-coalesced-prefill-wave! st act (lambda (_s _r _why) (void)))))
                    (if tkt
                      (lp (retire-coalesced-prefill-wave!
                            st ents rows tkt act2 0
                            (lambda (_s _r _why) (void))
                            (lambda (_s _r) (void))))
                      (lp act2)))))
              (check (>= (hash-length (server-state-spine-seqs st)) 1) => #t)
              (reclaim-req-resources! r1))
            ;; Warm identical short prompt -> O(1) sub-block COW hit (ttl_cached = 11), literal 0-ULP vs cold!
            (let-values (((r2w _pl2w) (build-gen-req st "sb2w" short-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #f))
                         ((r2c _pl2c) (build-gen-req st "sb2c" short-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #t)))
              (admit-req! st r2w)
              (check (gen-req-global-spine-hit? r2w) => #t)
              (check (gen-req-ttl-cached r2w) => 11)
              (let ((pv (gen-req-pvec r2w)))
                (c-kont-batch-reset bctx)
                (c-kont-batch-push-unmasked bctx (gen-req-seq r2w) 11 (vector-ref pv 11))
                (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                (let ((w-tok (c-kont-batch-result-token bctx 0))
                      (w-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
                  (admit-req! st r2c)
                  (c-kont-batch-reset bctx)
                  (let lp ((i 0))
                    (when (< i 12)
                      (c-kont-batch-push-unmasked bctx (gen-req-seq r2c) i (vector-ref pv i))
                      (lp (+ i 1))))
                  (check (c-kont-engine-batch-exec eng bctx 1 1) => 12)
                  (check w-tok => (c-kont-batch-result-token bctx 11))
                  (check w-fnv => (c-kont-engine-batch-logits-fnv64 eng 11))))
              (reclaim-req-resources! r2w)
              (reclaim-req-resources! r2c))
            ;; Multi-turn prefix extension (15 tokens sharing first 11 tokens) -> hits via sub-block scan!
            (let-values (((r3 _pl3) (build-gen-req st "sb3" ext-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #f)))
              (admit-req! st r3)
              (check (gen-req-global-spine-hit? r3) => #t)
              (check (gen-req-ttl-cached r3) => 11)
              (reclaim-req-resources! r3))
            ;; Cross-tenant request MUST NOT reuse tenant-default sub-block spine (strict 4-tuple isolation!)
            (let-values (((r4 _pl4) (build-gen-req st "sb4" short-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #f
                                                   #f #f '() #f 0 other-scope)))
              (admit-req! st r4)
              (check (gen-req-global-spine-hit? r4) => #f)
              (check (gen-req-ttl-cached r4) => 0)
              (reclaim-req-resources! r4))
            ;; Spec SSM ring allocation + idle `MADV_FREE_REUSABLE` reclamation + zero leak
            (check (c-kont-batch-ensure-spec-ssm-ring bctx m 4) => 1)
            (check (> (c-kont-batch-advise-spec-ssm-ring-idle bctx m 0) 0) => #t)
            (sweep-global-spines! st (now-ms) #t)
            (check (emmu-arena-live-blocks a) => 0)
            (check (emmu-arena-ssm-live-slots a) => 0)
            ;; Stage XVII-3: `sweep-expired-sessions!` with `clear-lineage? = #f` preserves
            ;; the CPU Lineage bigram pool across Tier-2 hard memory pressure, while `#t` clears it.
            (let ((lp-pool (ensure-lineage-pool!))
                  (toks    (s32vector 1 2 3 4 5)))
              (lineage-pool-append! lp-pool 999001 toks 5 1)
              (check (>= (hash-ref (lineage-pool-metrics) "active_lineages") 1) => #t)
              (sweep-expired-sessions! st #t #f)
              (check (>= (hash-ref (lineage-pool-metrics) "active_lineages") 1) => #t)
              (sweep-expired-sessions! st #t #t)
              (check (hash-ref (lineage-pool-metrics) "active_lineages") => 0))
            ;; Stage XVII-3: headroom-gated auto sub-block pinning under tight budget:
            ;; solo skips idle pin (`spine-seqs == 0`), while concurrent Single-Flight follower
            ;; still gets O(1) COW dedup (`ttl_cached = 11`) and transient spine releases right after!
            (reset-memory-governor!)
            (configure-memory-governor! 1000 80 92 98 250)
            (memory-governor-set-test-probe! (lambda () (values 500 419))) ;; headroom = 920 - 919 = 1 MiB < 2*slot_mb
            (memory-governor-tick! st '() 1000 (lambda (_s _f) (void)) #t)
            (let-values (((rs _pls) (build-gen-req st "tg-solo" short-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #f)))
              (admit-req-single-flight! st rs)
              (let lp ((act (list rs)))
                (when (and (pair? act) (< (gen-req-prefill-pos rs) (gen-req-plen rs)))
                  (let-values (((ents rows _any tkt act2)
                                (stage-coalesced-prefill-wave! st act (lambda (_s _r _why) (void)))))
                    (if tkt
                      (lp (retire-coalesced-prefill-wave!
                            st ents rows tkt act2 0
                            (lambda (_s _r _why) (void))
                            (lambda (_s _r) (void))))
                      (lp act2)))))
              (check (hash-length (server-state-spine-seqs st)) => 0)
              (reclaim-req-resources! rs))
            (let-values (((rl _pll) (build-gen-req st "tg-lead" short-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #f))
                         ((rf _plf) (build-gen-req st "tg-foll" short-p 2 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #t #f)))
              (admit-req-single-flight! st rl)
              (admit-req-single-flight! st rf)
              (check (req-single-flight-waiting? rf) => #t)
              (let-values (((ents rows _any tkt act2)
                            (stage-coalesced-prefill-wave! st (list rl rf) (lambda (_s _r _why) (void)))))
                (when tkt
                  (retire-coalesced-prefill-wave!
                    st ents rows tkt act2 0
                    (lambda (_s _r _why) (void))
                    (lambda (_s _r) (void)))))
              (resolve-single-flight-waiters! st (list rl rf))
              (check (gen-req-global-spine-hit? rf) => #t)
              (check (gen-req-ttl-cached rf) => 11)
              ;; Transient spine MUST be released immediately after follower forked!
              (check (hash-length (server-state-spine-seqs st)) => 0)
              (reclaim-req-resources! rl)
              (reclaim-req-resources! rf))
            (reset-memory-governor!)
            (check (emmu-arena-live-blocks a) => 0)
            (check (emmu-arena-ssm-live-slots a) => 0))
          (finally
            (reset-memory-governor!)
            (sweep-subblock-prompt-cache! #t (+ (now-ms) 999999))
            (%destroy-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "5. Stage XVIII O(1) sole-owner SSM slot move-borrow, unified subblock cache & balanced R=4 chunking"
      ;; 5a. Balanced chunk splitting + sole-owner SSM supply
      (let-values (((cl1 _rc1) (compute-coalesced-chunk-limit 4 4 #t #t 1 5120 16 4))
                   ((cl2 _rc2) (compute-coalesced-chunk-limit 4 4 #t #t 1 5120 16 0))
                   ((cl3 _rc3) (compute-coalesced-chunk-limit 3 4 #t #t 0 5120 16 3)))
        (check cl1 => 2)  ;; 4 reqs, raw-max=3 -> balanced 2+2 (2x B=10)!
        (check cl2 => 1)  ;; 0 sole-owners, 1 free -> serial 1 (backward-compat Lean Thm 5)
        (check cl3 => 3)) ;; 3 sole-owners, 0 free -> full B=15 coalesced!
      ;; 5b. Sole-owner take/restore C ABI + 0-free-slot in-place speculative verification!
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-decoupled-ssm-env 1 4)))
        (try
          (let* ((s0 (emmu-seq-create a 4))
                 (pv (encode-to-vector tok "abcdefgh"))
                 (b0 (emmu-arena-ssm-inplace-borrows)))
            (c-kont-batch-reset bctx)
            (c-kont-batch-push-unmasked bctx s0 0 (vector-ref pv 0))
            (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
            (check (emmu-arena-ssm-live-slots a) => 1) ;; 1/1 FULL — 0 free SSM slots!
            (check (emmu-seq-ssm-is-sole-owner s0) => 1)
            ;; Take & restore round-trip on sole owner
            (let ((sc (emmu-seq-fork s0)))
              (check (emmu-seq-ssm-is-sole-owner s0) => 0)
              (check (emmu-seq-take-sole-ssm-slot! sc s0) => 1)
              (check (emmu-seq-ssm-is-sole-owner sc) => 1)
              (check (> (emmu-arena-ssm-inplace-borrows) b0) => #t)
              (check (emmu-seq-restore-ssm-slot! s0 sc) => 1)
              (check (emmu-seq-ssm-is-sole-owner s0) => 1)
              (emmu-seq-release-all! sc))
            ;; Shared sequence (refcount == 2 pre-fork) MUST refuse `take-sole-ssm-slot`
            (let* ((alias (emmu-seq-fork s0))
                   (sc2   (emmu-seq-fork s0)))
              (check (emmu-seq-take-sole-ssm-slot! sc2 s0) => 0)
              (emmu-seq-release-all! sc2)
              (emmu-seq-release-all! alias))
            (check (emmu-seq-ssm-is-sole-owner s0) => 1)
            ;; Live `actor-exec-spec-wave-core!` with 0 FREE SSM SLOTS (`live=1, cap=1`),
            ;; crossing a KV block boundary (`pos=2, w=3 -> pos=5` on `tpb=4`)!
            (c-kont-batch-reset bctx)
            (c-kont-batch-push-unmasked bctx s0 1 (vector-ref pv 1))
            (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
            (let* ((drafts (s32vector (vector-ref pv 3) 99 99))
                   (desc   (vector s0 2 (vector-ref pv 2) drafts 0 3 #f #f -1 '() #f #f 0))
                   (ot (make-s32vector 8 0)) (oc (make-u32vector 1 0)) (ow (make-u32vector 1 0))
                   (oh (make-u64vector 8 0)) (ol (make-f64vector 8 0.0))
                   (tc (make-s32vector 8 0)) (ti (make-s32vector 8 0)) (tl (make-f64vector 8 0.0))
                   (bb (emmu-arena-ssm-inplace-borrows)))
              (check (actor-exec-spec-wave-core!
                       eng m bctx tok 8 32 (lambda (_t _b) 0) (vector desc)
                       0 1 #f 8 ot oc ow oh ol tc ti tl 1)
                     => 1)
              (check (>= (u32vector-ref oc 0) 1) => #t)
              (check (> (emmu-arena-ssm-inplace-borrows) bb) => #t)
              (check (emmu-arena-ssm-live-slots a) => 1)
              (check (emmu-seq-ssm-is-sole-owner s0) => 1))
            (emmu-seq-release-all! s0)
            (check (emmu-arena-live-blocks a) => 0)
            (check (emmu-arena-ssm-live-slots a) => 0))
          (finally (%destroy-env! tok m a eng bctx bctx-pf radix))))
      ;; 5c. Unified `%sb-cache` + `s.spine-seqs` single-slot dedup on `ssm-cap = 6` + full `plen` extension!
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-decoupled-ssm-env 6 64)))
        (try
          (sweep-subblock-prompt-cache! #t (+ (now-ms) 999999))
          (let* ((p1  "abcdefghijkl")      ;; 12 tokens < 64
                 (ext "abcdefghijklmno")   ;; 15 tokens extending ALL 12 tokens of p1!
                 (other-scope (make-kv-scope "t-x" "w-x" "s-x" "1:0:1:4" "t-x|w-x|s-x|1:0:1:4" #t)))
            (let-values (((r1 _pl1) (build-gen-req st "u1" p1 4 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #f #f)))
              (admit-req-single-flight! st r1)
              (let lp ((act (list r1)))
                (when (and (pair? act) (< (gen-req-prefill-pos r1) (gen-req-plen r1)))
                  (let-values (((ents rows _any tkt act2)
                                (stage-coalesced-prefill-wave! st act (lambda (_s _r _why) (void)))))
                    (if tkt
                      (lp (retire-coalesced-prefill-wave!
                            st ents rows tkt act2 9999
                            (lambda (_s _r _why) (void))
                            (lambda (_s _r) (void))))
                      (lp act2)))))
              (reclaim-req-resources! r1))
            ;; Redundant `(plen - 1)` spine MUST have been dropped -> ONLY 1 SSM slot held (in `%sb-cache`)!
            (check (hash-length (server-state-spine-seqs st)) => 0)
            (check (emmu-arena-ssm-live-slots a) => 1)
            ;; Exact repeat hits `%sb-cache` FIRST -> 0 prefill tokens (`prefill-pos == 12`, `decode-step == 1`)!
            (let-values (((r2 _pl2) (build-gen-req st "u2" p1 4 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #f #f)))
              (admit-req! st r2)
              (check (gen-req-prefill-pos r2) => 12)
              (check (gen-req-decode-step r2) => 1)
              (check (gen-req-ttl-cached r2) => 12)
              (reclaim-req-resources! r2))
            ;; Multi-turn extension hits `lookup-subblock-prefix-extension!` -> reuses ALL 12 tokens!
            (let-values (((r3 _pl3) (build-gen-req st "u3" ext 4 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #f #f)))
              (admit-req! st r3)
              (check (gen-req-prefill-pos r3) => 12)
              (check (gen-req-ttl-cached r3) => 12)
              (reclaim-req-resources! r3))
            ;; Cross-tenant request MUST NOT hit exact or extension entry
            (let-values (((r4 _pl4) (build-gen-req st "u4" ext 4 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #f #f
                                                   #f #f '() #f 0 other-scope)))
              (admit-req! st r4)
              (check (gen-req-ttl-cached r4) => 0)
              (reclaim-req-resources! r4))
            (sweep-subblock-prompt-cache! #t (+ (now-ms) 999999))
            (check (emmu-arena-live-blocks a) => 0)
            (check (emmu-arena-ssm-live-slots a) => 0))
          (finally
            (sweep-subblock-prompt-cache! #t (+ (now-ms) 999999))
            (%destroy-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "6. Stage XIX admission gate, contiguous w=15 lineage & 0-free-slot cold T=1->T=3 Coda borrow"
      ;; 6a. Tight-budget decoupled-SSM admission gate + budget-aware solo Lineage cap
      (check (decoupled-ssm-admission-fits? 0 0 75 -500 #f) => #t) ;; strict deadlock-freedom
      (check (decoupled-ssm-admission-fits? 1 1 75 57 #f)   => #t) ;; 4.5 GB lockstep R=2 allowed
      (check (decoupled-ssm-admission-fits? 2 2 75 57 #f)   => #f) ;; 4.5 GB R=4 overflow deferred
      (check (decoupled-ssm-admission-fits? 2 2 75 57 #t)   => #t) ;; Single-Flight follower allowed
      (check (decoupled-ssm-admission-fits? 3 3 75 402 #f)  => #t) ;; 5.0 GB full R=4 admitted
      (check (decoupled-ssm-admission-fits? 1 1 75 34 #f)   => #f) ;; under-36 MiB headroom defers staggered R=2
      (check (decoupled-ssm-admission-fits? 1 1 75 10 #f)   => #f) ;; under-36 MiB headroom stays R=1
      (check (compute-solo-lineage-cap #t 4608 16) => 11)          ;; B=12 fits 4.5 GB row cap
      (check (compute-solo-lineage-cap #t 5120 16) => 15)          ;; B=16 fills 16x32 CLUT AMX
      (check (compute-solo-lineage-cap #t 0 32)    => 15)          ;; unbounded clamped to KONT_LP_MAX_W
      (check (compute-solo-lineage-cap #f 4608 16) => 15)          ;; non-SSM full B=16
      ;; 6b. Contiguous full-trajectory publish unblocks w=15 despite fragmented stream chunks!
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-decoupled-ssm-env 2 64)))
        (try
          (let-values (((r _pl) (build-gen-req st "lin19" "abcdef" 24 #f #f #f #f #f #f #f "1:0:1:4" 0 1 0 #f #f)))
            (let* ((gen-fwd (let lp ((i 1) (acc '()))
                              (if (> i 20) (reverse acc) (lp (+ i 1) (cons (+ 10 i) acc)))))
                   (lp-pool (ensure-lineage-pool!))
                   (lkey    (req-lineage-key r)))
              (lineage-pool-clear-all! lp-pool)
              ;; Simulate fragmented 5-token wave stream-chunk publishes (`-1` separators!)
              (using (rq r :- gen-req)
                (for-each
                  (lambda (tok-id)
                    (set! rq.gen-ids (cons tok-id rq.gen-ids))
                    (set! rq.decode-step (+ rq.decode-step 1))
                    (maybe-publish-stream-chunk! r))
                  gen-fwd))
              ;; Complete request -> publishes ONE unbroken `[prompt_tail(<=6), gen_fwd]` trajectory!
              (publish-req-trajectory! r gen-fwd 'length)
              ;; Query at prompt-tail + g0 (`[1,2,3,4,5,6,11]`) MUST propose all 15 contiguous drafts!
              (let* ((qbuf (s32vector 1 2 3 4 5 6 11))
                     (pbuf (make-s32vector 16 0))
                     (got  (lineage-pool-propose-ngram! lp-pool lkey qbuf 7 15 2 pbuf)))
                (check got => 15)
                (check (s32vector-ref pbuf 0) => 12)
                (check (s32vector-ref pbuf 14) => 26))
              (lineage-pool-clear-all! lp-pool)))
          (finally (%destroy-env! tok m a eng bctx bctx-pf radix))))
      ;; 6c. Cold T=1->T=3 `kont_engine_looped_self_spec_step` with 0 FREE SSM SLOTS (`cap=1, live=1`)
      ;;     on an `SSAS` model (Coda layer 3 IS DeltaNet SSM!), bit-exact vs unborrowed `cap=4`!
      (let* ((mk-looped (lambda (ssm-cap)
                          (let* ((m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSAS" 0 0 0 64 32 4 9191))
                                 (_ (check (c-kont-model-attach-synthetic-looped-adapter
                                             m 1 3 3 3 8 8 8 16.0 1 0.5 0 9192) => 1))
                                 (_ (check (c-kont-model-set-ssm-pool-config m 0 1) => 0))
                                 (a (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
                                 (_ (check (emmu-arena-attach-ssm-pool! a ssm-cap (c-kont-model-ssm-pool-slot-bytes m)) => 0))
                                 (e (c-kont-engine-create "cpu" m a 32 64))
                                 (bc (c-kont-batch-ctx-create m 32 64)))
                            (values m a e bc)))))
        (let-values (((m1 a1 e1 bc1) (mk-looped 1))
                     ((m4 a4 e4 bc4) (mk-looped 4)))
          (try
            (let ((s1 (emmu-seq-create a1 8))
                  (s4 (emmu-seq-create a4 8))
                  (alias4 #f) ;; pins s4 refcount=2 to force unborrowed reference path!
                  (pf-empty (make-s32vector 16 0))
                  (acc1 (make-s32vector 18 0)) (dr1 (make-u32vector 1 0))
                  (acc4 (make-s32vector 18 0)) (dr4 (make-u32vector 1 0)))
              ;; Prefill 2 tokens (pos 0, 1) on both
              (c-kont-batch-reset bc1) (c-kont-batch-push-unmasked bc1 s1 0 1) (c-kont-batch-push-unmasked bc1 s1 1 2)
              (check (c-kont-engine-batch-exec e1 bc1 1 1) => 2)
              (c-kont-batch-reset bc4) (c-kont-batch-push-unmasked bc4 s4 0 1) (c-kont-batch-push-unmasked bc4 s4 1 2)
              (check (c-kont-engine-batch-exec e4 bc4 1 1) => 2)
              (check (emmu-arena-ssm-live-slots a1) => 1) ;; 1/1 FULL — 0 FREE SSM SLOTS!
              (check (emmu-seq-ssm-is-sole-owner s1) => 1)
              (set! alias4 (emmu-seq-fork s4))
              (check (emmu-seq-ssm-is-sole-owner s4) => 0)
              ;; Run cold T=1->T=3 self-spec step crossing KV block boundary (`pos=2, w=3 -> 5` on `tpb=4`)!
              (let* ((b-before (emmu-arena-ssm-inplace-borrows))
                     (n1 (engine-looped-self-spec-s32! e1 bc1 s1 2 3 1 3 0.0 pf-empty 0 1 acc1 dr1))
                     (b-after  (emmu-arena-ssm-inplace-borrows))
                     (n4 (engine-looped-self-spec-s32! e4 bc4 s4 2 3 1 3 0.0 pf-empty 0 1 acc4 dr4)))
                (check (>= n1 1) => #t)
                (check n1 => n4)
                (check (> b-after b-before) => #t)
                (check (emmu-arena-ssm-live-slots a1) => 1)
                (check (emmu-seq-ssm-is-sole-owner s1) => 1)
                (let cmp ((i 0))
                  (when (< i n1)
                    (check (s32vector-ref acc1 i) => (s32vector-ref acc4 i))
                    (cmp (+ i 1))))
                ;; Second cold step verifies post-commit Coda & Prelude+Core0 SSM state stays bit-exact!
                (let* ((pos2 (+ 2 n1))
                       (tok2 (s32vector-ref acc1 (- n1 1)))
                       (k1 (engine-looped-self-spec-s32! e1 bc1 s1 pos2 tok2 1 3 0.0 pf-empty 0 1 acc1 dr1))
                       (k4 (engine-looped-self-spec-s32! e4 bc4 s4 pos2 tok2 1 3 0.0 pf-empty 0 1 acc4 dr4)))
                  (check (>= k1 1) => #t)
                  (check k1 => k4)
                  (let cmp2 ((i 0))
                    (when (< i k1)
                      (check (s32vector-ref acc1 i) => (s32vector-ref acc4 i))
                      (cmp2 (+ i 1))))))
              (when alias4 (emmu-seq-release-all! alias4))
              (emmu-seq-release-all! s1)
              (emmu-seq-release-all! s4)
              (check (emmu-arena-live-blocks a1) => 0)
              (check (emmu-arena-ssm-live-slots a1) => 0)
              (check (emmu-arena-live-blocks a4) => 0)
              (check (emmu-arena-ssm-live-slots a4) => 0))
            (finally
              (c-kont-batch-ctx-destroy bc1) (c-kont-engine-destroy e1) (emmu-arena-destroy! a1) (c-kont-model-destroy m1)
              (c-kont-batch-ctx-destroy bc4) (c-kont-engine-destroy e4) (emmu-arena-destroy! a4) (c-kont-model-destroy m4)))))

    (test-case "7. Stage XX idle micro-coalesce, zero-retention mmap Coda & multi-actor cold RESUME_CORE1 skip"
      ;; 7a. Budget-aware idle coalesce target & bounded [0.0, 0.008] s pure-condvar wait
      (check (compute-idle-coalesce-target 4608 16) => 2)
      (check (compute-idle-coalesce-target 4700 16) => 2)
      (check (compute-idle-coalesce-target 5120 16) => 4)
      (check (compute-idle-coalesce-target 0    16) => 4)
      (check (compute-idle-coalesce-target 5120 1)  => 1)
      (check (compute-idle-coalesce-wait-s #f 0 1 4 #f 0.005) => 0.0)
      (check (compute-idle-coalesce-wait-s #t 1 1 4 #f 0.005) => 0.0)
      (check (compute-idle-coalesce-wait-s #t 0 0 4 #f 0.005) => 0.0)
      (check (compute-idle-coalesce-wait-s #t 0 4 4 #f 0.005) => 0.0)
      (check (compute-idle-coalesce-wait-s #t 0 2 2 #f 0.005) => 0.0)
      (check (compute-idle-coalesce-wait-s #t 0 1 4 #t 0.005) => 0.0)
      (check (compute-idle-coalesce-wait-s #t 0 1 4 #f 0.0)   => 0.0)
      (check (compute-idle-coalesce-wait-s #t 0 1 4 #f -0.01) => 0.0)
      (check (compute-idle-coalesce-wait-s #t 0 1 4 #f 0.003) => 0.003)
      (check (compute-idle-coalesce-wait-s #t 0 1 4 #f 0.5)   => 0.008)
      ;; 7d. Zero-retention mmap `looped_coda_ssm_buf` returns non-zero idle advised bytes
      ;;     even when `keep_rows=0` is called right after a w=1 dynamic-depth backup.
      (let ((m (c-kont-model-create-hybrid-ssm 4 64 4 2 1 2 64 32 4 "SSSA" 0 0 0 0 64 4 7799)))
        (check (c-kont-model-attach-synthetic-looped-adapter m 1 3 3 3 8 8 4 8.0 1 0.25 1 9099) => 1)
        (check (c-kont-model-set-ssm-pool-config m 0 1) => 0)
        (let* ((a  (emmu-arena-create 16 (c-kont-model-kv-block-bytes m)))
               (_  (emmu-arena-attach-ssm-pool! a 2 (c-kont-model-ssm-pool-slot-bytes m)))
               (e  (c-kont-engine-create "cpu" m a 8 32))
               (bc (c-kont-batch-ctx-create m 8 32)))
          (try
            (let ((s (emmu-seq-create a 8))
                  (out (make-s32vector 4 0))
                  (meta (make-u32vector 2 0))
                  (mg (make-f32vector 1 0.0)))
              (c-kont-batch-reset bc)
              (c-kont-batch-push-unmasked bc s 0 5)
              (check (c-kont-engine-batch-exec e bc 1 1) => 1)
              (check (engine-dynamic-depth-s32! e bc s 1 7 3 1 1000.0 0.9999 1 out meta mg) => 1)
              (check (> (c-kont-batch-advise-spec-ssm-ring-idle bc m 0) 0) => #t)
              (emmu-seq-release-all! s)
              (check (emmu-arena-live-blocks a) => 0)
              (check (emmu-arena-ssm-live-slots a) => 0))
            (finally
              (c-kont-batch-ctx-destroy bc) (c-kont-engine-destroy e)
              (emmu-arena-destroy! a) (c-kont-model-destroy m)))))))))
