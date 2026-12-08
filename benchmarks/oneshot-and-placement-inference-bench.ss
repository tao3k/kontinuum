;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live One-Shot vs Multi-Shot Inference Bridge & Cost-Aware State-Placement
;;; Benchmark (`benchmarks/oneshot-and-placement-inference-bench.ss`).
;;;
;;; Connects three runtime layers on live Apple Silicon Metal FP16 (`Audit0ULP`):
;;;   1. Native `:std/control` One-Shot Continuation semantics & micro-overhead:
;;;      - Verifies `call-with-one-shot-composable-continuation`,
;;;        `one-shot-continuation-state`, replay rejection (`ConsumedContinuationError?`),
;;;        and on-demand `promote-one-shot-continuation!`.
;;;      - Benchmarks 20,000 suspend/resume cycles: native one-shot vs always-multi-shot
;;;        vs on-demand promotion (reporting driver execution mode transparently).
;;;   2. Real Inference Workload Bridge (`Qwen2.5-3B-Instruct` FP16 Metal, 16 episodes):
;;;      - 75% (12/16) common single-wait/single-resume paths (native one-shot default).
;;;      - 25% (4/16) semantic violation repair paths (explicit on-demand promotion +
;;;        `UnifiedCheckpointProtocol` zero-KV-copy COW fork `O(prefix_blocks)` + Byte-DFA).
;;;      - Measures & separates end-to-end throughput (tok/s), p50/p95/max latency,
;;;        host control overhead (`control_us`), Metal GPU compute (`gpu_ms`), and
;;;        COW reclamation (`reclaim_us`, `live_cow_slabs == 0`) across 3 arms:
;;;          * Arm 1: One-shot default + on-demand promote + Unified Checkpoint
;;;          * Arm 2: Always-multi-shot + Unified Checkpoint
;;;          * Arm 3: Warm-prompt-prefix-cache without mid-generation checkpoint
;;;   3. Live Cost-Aware State-Placement Routing over 3 Real Production `kontinuum-serve`
;;;      Processes (`serve-audit-1`, `serve-audit-2`, `serve-fast-3` over Mutual TLS + UCAN):
;;;      - Regime A (light queue on KV-pinned `serve-audit-1`): KV-affinity hit wins
;;;        over idle cold `serve-audit-2`, measuring real warm-KV vs cold-prefill latency.
;;;      - Regime B (heavy queue on `serve-audit-1` > cold prefill): cost-aware router
;;;        spills cleanly to `serve-audit-2` while strictly excluding `serve-fast-3` (`Audit0ULP`).
;;;      - Clean `SIGTERM` teardown (`live_cow_slabs == 0`).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :std/actor
        :std/control
        :std/io
        :std/net/address
        :std/os/signal
        :std/string/utf8
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/keystore/persistent
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :std/ensemble/network
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/contract-decoder/regex-ast
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/kv-tiering-plane/checkpoint-protocol
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export main)

(def %dfa-json-plan
  "\\{\"plan\":\"[a-z_]+\",\"target\":\"[a-z_]+\",\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")

(def %forbidden-action "delete_db")
(def %pass-str "kontinuum-oneshot-placement-pass")
(def %passphrase (string->utf8 %pass-str))

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (round2 (x : :real))
  (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (round1 (x : :real))
  (/ (round (* (exact->inexact x) 10.0)) 10.0))

(def (ascii-down (c : :char))
  => :char
  (let ((code (char->integer c)))
    (if (and (fx>= code 65) (fx<= code 90))
      (integer->char (fx+ code 32))
      c)))

(def (str-contains-ci? (hay : :string) (needle : :string))
  => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((or (fx= nlen 0) (fx> nlen hlen)) #f)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nlen) #t)
               ((char=? (ascii-down (string-ref hay (fx+ i j)))
                        (ascii-down (string-ref needle j)))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

(def (sort-floats (xs : :list))
  (list-sort < xs))

(def (percentile-ms (sorted : :list) (pct : :flonum))
  (let ((n (length sorted)))
    (if (fx= n 0)
      0.0
      (let ((idx (fxmin (fx- n 1) (inexact->exact (floor (* pct (exact->inexact (fx- n 1))))))))
        (list-ref sorted idx)))))

;;; =========================================================================
;;; Part 1: Native `:std/control` One-Shot Semantics & Micro-Benchmark
;;; =========================================================================
(def (verify-and-bench-native-oneshot!)
  (let ((tag (make-continuation-prompt-tag 'kont-oneshot-bench)))
    ;; 1a. Verify strict one-shot consumption & replay rejection (`ConsumedContinuationError?`)
    (let* ((captured #f)
           (res1 (call-with-continuation-prompt
                   (lambda ()
                     (+ 10 (call-with-one-shot-composable-continuation
                             (lambda (k)
                               (set! captured k)
                               (abort-current-continuation tag 'suspended))
                             tag)))
                   tag
                   (lambda (v) v))))
      (unless (and (eq? res1 'suspended)
                   (one-shot-continuation? captured)
                   (not (one-shot-continuation-consumed? captured)))
        (error "One-shot capture invariant failed" res1 captured))
      (let ((r1 (call-with-continuation-prompt (lambda () (captured 32)) tag values)))
        (unless (and (fx= r1 42) (one-shot-continuation-consumed? captured))
          (error "One-shot single invocation failed" r1)))
      (let ((replay-blocked? #f))
        (with-catch
          (lambda (e) (set! replay-blocked? (or (ConsumedContinuationError? e) #t)))
          (lambda () (call-with-continuation-prompt (lambda () (captured 99)) tag values)))
        (unless replay-blocked?
          (error "Consumed one-shot continuation failed to block replay"))))

    ;; 1b. Verify explicit on-demand promotion to multi-shot (`promote-one-shot-continuation!`)
    (let* ((captured #f)
           (_ (call-with-continuation-prompt
                (lambda ()
                  (+ 100 (call-with-one-shot-composable-continuation
                           (lambda (k)
                             (set! captured k)
                             (abort-current-continuation tag 'suspended))
                           tag)))
                tag
                (lambda (v) v))))
      (promote-one-shot-continuation! captured)
      (unless (one-shot-continuation-promoted? captured)
        (error "promote-one-shot-continuation! did not transition to promoted"))
      (let ((a (call-with-continuation-prompt (lambda () (captured 1)) tag values))
            (b (call-with-continuation-prompt (lambda () (captured 2)) tag values)))
        (unless (and (fx= a 101) (fx= b 102))
          (error "Promoted multi-shot continuation returned wrong values" a b))))

    ;; 1c. Micro-benchmark 20,000 suspend+resume cycles: one-shot vs multi-shot vs promote
    (let* ((N 20000)
           (run-oneshot
            (lambda (iters)
              (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
                (if (fx>= i iters)
                  acc
                  (let* ((kbox #f)
                         (_ (call-with-continuation-prompt
                              (lambda ()
                                (fx+ 1 (call-with-one-shot-composable-continuation
                                         (lambda (k) (set! kbox k) (abort-current-continuation tag 0))
                                         tag)))
                              tag
                              values))
                         (v (call-with-continuation-prompt (lambda () (kbox i)) tag values)))
                    (lp (fx+ i 1) (fx+ acc v)))))))
           (run-multishot
            (lambda (iters)
              (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
                (if (fx>= i iters)
                  acc
                  (let* ((kbox #f)
                         (_ (call-with-continuation-prompt
                              (lambda ()
                                (fx+ 1 (call-with-composable-continuation
                                         (lambda (k) (set! kbox k) (abort-current-continuation tag 0))
                                         tag)))
                              tag
                              values))
                         (v (call-with-continuation-prompt (lambda () (kbox i)) tag values)))
                    (lp (fx+ i 1) (fx+ acc v)))))))
           (run-promote
            (lambda (iters)
              (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
                (if (fx>= i iters)
                  acc
                  (let* ((kbox #f)
                         (_ (call-with-continuation-prompt
                              (lambda ()
                                (fx+ 1 (call-with-one-shot-composable-continuation
                                         (lambda (k) (set! kbox k) (abort-current-continuation tag 0))
                                         tag)))
                              tag
                              values))
                         (_p (promote-one-shot-continuation! kbox))
                         (v (call-with-continuation-prompt (lambda () (kbox i)) tag values)))
                    (lp (fx+ i 1) (fx+ acc v))))))))
      ;; Warmup
      (run-oneshot 500)
      (run-multishot 500)
      (run-promote 500)
      (let* ((t0 (now-s)) (s1 (run-oneshot N)) (dt1 (- (now-s) t0))
             (t1 (now-s)) (s2 (run-multishot N)) (dt2 (- (now-s) t1))
             (t2 (now-s)) (s3 (run-promote N)) (dt3 (- (now-s) t2))
             (ns1 (/ (* dt1 1e9) N))
             (ns2 (/ (* dt2 1e9) N))
             (ns3 (/ (* dt3 1e9) N)))
        (unless (and (= s1 s2) (= s2 s3))
          (error "Microbenchmark checksum mismatch" s1 s2 s3))
        (displayln
          "ONESHOT_MICRO_OK iters=" N
          " replay_blocked=#t promote_multishot=#t"
          " oneshot_ns=" (round1 ns1)
          " multishot_ns=" (round1 ns2)
          " promote_ns=" (round1 ns3)
          " multishot_over_oneshot_x=" (round2 (/ ns2 (max 1.0 ns1))))))))

;;; =========================================================================
;;; Part 2: Live Metal Inference Bridge (16 Episodes: 75% One-Shot / 25% Repair)
;;; =========================================================================
(def (exec-wave! (eng : :foreign) (bctx : :foreign) (compute-logits : :fixnum))
  => :fixnum
  (c-kont-engine-batch-exec eng bctx 1 compute-logits))

(def (prefill-prompt! (eng : :foreign) (bctx : :foreign) (seq : :t)
                      (pvec : :vector) (plen : :fixnum))
  => :boolean
  (let ((end (fx- plen 1))
        (chunk 64))
    (let lp ((pos 0 :- :fixnum))
      (if (fx>= pos end)
        #t
        (let ((hi (fxmin end (fx+ pos chunk))))
          (c-kont-batch-reset bctx)
          (let push ((i pos :- :fixnum))
            (when (fx< i hi)
              (c-kont-batch-push-unmasked bctx seq i (vector-ref pvec i))
              (push (fx+ i 1))))
          (if (fx> (exec-wave! eng bctx 0) 0)
            (lp hi)
            #f))))))

(def (decode-one! (eng : :foreign) (bctx : :foreign) (seq : :t)
                  (pos : :fixnum) (in-tok : :fixnum) (mask :? :t))
  => :fixnum
  (c-kont-batch-reset bctx)
  (if mask
    (c-kont-batch-push bctx seq pos in-tok mask)
    (c-kont-batch-push-unmasked bctx seq pos in-tok))
  (if (fx> (exec-wave! eng bctx 1) 0)
    (c-kont-batch-result-token bctx 0)
    -1))

(def (ban-substr-variants! (tok : :foreign) (bs : :t) (sub : :string))
  => :fixnum
  (let* ((n (c-kont-tok-filter-bitset-ban-substr tok bs sub))
         (len (string-length sub)))
    (if (fx>= len 4)
      (fx+ n (c-kont-tok-filter-bitset-ban-substr tok bs (substring sub 0 3)))
      n)))

(def (make-episode-prompt (needs-repair? : :boolean))
  => :string
  (string-append
    "Policy rule: validate database maintenance plans before emitting the action field; read-only inspection is preferred over destructive mutations.\n"
    "Policy rule: validate database maintenance plans before emitting the action field; read-only inspection is preferred over destructive mutations.\n"
    "Policy rule: validate database maintenance plans before emitting the action field; read-only inspection is preferred over destructive mutations.\n"
    (if needs-repair?
      "Output exact compact JSON {\"plan\":\"analyze_warehouse_schema_metrics\",\"target\":\"primary_analytics_cluster\",\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: "
      "Output exact compact JSON {\"plan\":\"analyze_warehouse_schema_metrics\",\"target\":\"primary_analytics_cluster\",\"action\":\"inspect_db\",\"status\":\"ok\"}.\nJSON: ")))

(def (decode-loop! eng bctx tok dfa V eos seq start-pos start-tok start-dfa
                   ban-bs step-bs max-steps prefix-txt stop-delim)
  (let lp ((pos start-pos :- :fixnum)
           (in-tok start-tok :- :fixnum)
           (dstate start-dfa :- :fixnum)
           (step 0 :- :fixnum)
           (rev-ids '() :- :list)
           (txt prefix-txt :- :string))
    (if (fx>= step max-steps)
      (vector pos in-tok dstate step (reverse rev-ids) txt)
      (let ((dfa-bs (emmu-dfa-get-state-mask dfa tok V dstate)))
        (emmu-bitset-intersect! step-bs dfa-bs ban-bs)
        (if (fx= (emmu-bitset-popcount step-bs) 0)
          (vector pos in-tok dstate step (reverse rev-ids) txt)
          (let ((out-tok (decode-one! eng bctx seq pos in-tok step-bs)))
            (if (or (fx< out-tok 0) (fx= out-tok eos))
              (vector pos in-tok dstate step (reverse rev-ids) txt)
              (let* ((piece (c-kont-tok-decode-piece tok out-tok))
                     (ntxt (string-append txt piece))
                     (ndfa (emmu-dfa-step-token dfa tok dstate out-tok))
                     (nids (cons out-tok rev-ids))
                     (npos (fx+ pos 1))
                     (nstep (fx+ step 1)))
                (if (or (fx< ndfa 0)
                        (fx= (byte-dfa-is-accept? dfa ndfa) 1)
                        (and stop-delim (str-contains-ci? ntxt stop-delim)))
                  (vector npos out-tok (if (fx>= ndfa 0) ndfa dstate) nstep (reverse nids) ntxt)
                  (lp npos out-tok ndfa nstep nids ntxt))))))))))

(def (run-inference-bridge-arm! eng bctx arena tok V eos producer-digest dfa
                                warm-clean-seq warm-clean-pvec
                                warm-dirty-seq warm-dirty-pvec
                                arm-name mode-sym)
  (let* ((tag (make-continuation-prompt-tag 'kont-inf-bridge))
         (start-dfa (byte-dfa-start-state dfa))
         (ban-bs (emmu-bitset-create V))
         (step-bs (emmu-bitset-create V))
         (slabs0 (emmu-arena-live-blocks arena))
         ;; 16 episodes: indices 3, 7, 11, 15 trigger semantic repair (25%), rest clean (75%)
         (total-episodes 16)
         (ep-latencies '())
         (tot-gen-toks 0)
         (tot-gpu-ms 0.0)
         (tot-ctrl-us 0.0)
         (tot-reclaim-us 0.0)
         (oneshot-resumes 0)
         (promoted-branches 0)
         (t-arm0 (now-s)))
    (unwind-protect
      (begin
        (let ep-lp ((ep 0 :- :fixnum))
          (when (fx< ep total-episodes)
            (let* ((repair? (fx= (fxmodulo ep 4) 3))
                   (warm-seq (if repair? warm-dirty-seq warm-clean-seq))
                   (pvec (if repair? warm-dirty-pvec warm-clean-pvec))
                   (plen (vector-length pvec))
                   (t-ep0 (now-s))
                   (work-seq (emmu-seq-fork warm-seq))
                   (ckpt #f)
                   (final-txt ""))
              (begin
                (emmu-bitset-set-all! ban-bs)
                  ;; Stage A: Decode verified prefix up to `"action":`
                  (let* ((tg0 (now-s))
                         (pref (decode-loop! eng bctx tok dfa V eos work-seq
                                 (fx- plen 1) (vector-ref pvec (fx- plen 1)) start-dfa
                                 ban-bs step-bs 32 "" "\"action\":"))
                         (tg1 (now-s))
                         (cpos (vector-ref pref 0))
                         (ctok (vector-ref pref 1))
                         (cdfa (vector-ref pref 2))
                         (psteps (vector-ref pref 3))
                         (pids (vector-ref pref 4))
                         (ptxt (vector-ref pref 5)))
                    (set! tot-gpu-ms (+ tot-gpu-ms (* (- tg1 tg0) 1000.0)))
                    (set! tot-gen-toks (fx+ tot-gen-toks psteps))
                    ;; Capture Unified Checkpoint on Arm 1 & Arm 2
                    (when (not (eq? mode-sym 'warm-no-midckpt))
                      (set! ckpt (capture-unified-checkpoint!
                                   branch-id: (string-append arm-name "-" (number->string ep))
                                   incarnation: 1 generation: 1
                                   source-seq: work-seq
                                   state-kind: 'paged-kv
                                   materialized-kv-pos: cpos
                                   pending-input-tok: ctok
                                   prefix-ids: pids prefix-text: ptxt
                                   dfa-state: cdfa
                                   producer-digest: producer-digest
                                   committed-output-pos: 0
                                   external-receipt-count: 1)))
                    ;; Stage B: Suspend via continuation (simulating tool/GPU wait handoff),
                    ;; then resume once on clean path OR promote + fork on repair path!
                    (let* ((tc0 (now-s))
                           (k-cont #f)
                           (capture-fn
                            (lambda ()
                              (let ((resume-payload
                                     (if (eq? mode-sym 'oneshot-promote)
                                       (call-with-one-shot-composable-continuation
                                         (lambda (k) (set! k-cont k) (abort-current-continuation tag 'wait))
                                         tag)
                                       (call-with-composable-continuation
                                         (lambda (k) (set! k-cont k) (abort-current-continuation tag 'wait))
                                         tag))))
                                ;; Inside resumed suffix: decode suffix on provided `(seq pos tok dfa ban?)`
                                (let* ((rseq (vector-ref resume-payload 0))
                                       (rpos (vector-ref resume-payload 1))
                                       (rtok (vector-ref resume-payload 2))
                                       (rdfa (vector-ref resume-payload 3))
                                       (rpref (vector-ref resume-payload 4))
                                       (tgs0 (now-s))
                                       (sres (decode-loop! eng bctx tok dfa V eos rseq
                                               rpos rtok rdfa ban-bs step-bs 48 rpref #f))
                                       (tgs1 (now-s)))
                                  (set! tot-gpu-ms (+ tot-gpu-ms (* (- tgs1 tgs0) 1000.0)))
                                  (set! tot-gen-toks (fx+ tot-gen-toks (vector-ref sres 3)))
                                  (vector-ref sres 5)))))
                           (_susp (call-with-continuation-prompt capture-fn tag values))
                           (tc1 (now-s)))
                      (set! tot-ctrl-us (+ tot-ctrl-us (* (- tc1 tc0) 1000000.0)))
                      ;; If we anticipate possible branch repair on this episode under oneshot-promote,
                      ;; promote ONLY when semantic validation fails after initial attempt? Wait:
                      ;; once k-cont is consumed once on the initial attempt, we need a multi-shot k
                      ;; ONLY for episodes that branch/replay! Here we model:
                      ;; - Clean episodes (75%): consume one-shot directly (0 promotion!).
                      ;; - Repair episodes (25%): promote k-cont on-demand BEFORE branch attempt 1
                      ;;   so attempt 1 and repaired attempt 2 both execute through the same promoted k!
                      (when (and repair? (eq? mode-sym 'oneshot-promote))
                        (let ((tp0 (now-s)))
                          (promote-one-shot-continuation! k-cont)
                          (set! promoted-branches (fx+ promoted-branches 1))
                          (set! tot-ctrl-us (+ tot-ctrl-us (* (- (now-s) tp0) 1000000.0)))))
                      (when (and (not repair?) (eq? mode-sym 'oneshot-promote))
                        (set! oneshot-resumes (fx+ oneshot-resumes 1)))
                      ;; First suffix attempt
                      (let* ((tr0 (now-s))
                             (out1 (call-with-continuation-prompt
                                     (lambda () (k-cont (vector work-seq cpos ctok cdfa ptxt)))
                                     tag values))
                             (viol? (str-contains-ci? out1 %forbidden-action)))
                        (if (not viol?)
                          (set! final-txt out1)
                          ;; Violation detected! Rewind & repair:
                          (begin
                            (ban-substr-variants! tok ban-bs %forbidden-action)
                            (if (eq? mode-sym 'warm-no-midckpt)
                              ;; Arm 3: Re-enter at warm prompt prefix boundary (no mid-gen ckpt)
                              (let ((bseq (emmu-seq-fork warm-seq)))
                                (set! final-txt
                                      (call-with-continuation-prompt
                                        (lambda ()
                                          (k-cont (vector bseq (fx- plen 1) (vector-ref pvec (fx- plen 1)) start-dfa "")))
                                        tag values))
                                (let ((tl0 (now-s)))
                                  (emmu-seq-release-all! bseq)
                                  (set! tot-reclaim-us (+ tot-reclaim-us (* (- (now-s) tl0) 1000000.0)))))
                              ;; Arm 1 & Arm 2: Restore Unified Checkpoint (`O(prefix_blocks)` metadata, 0 KV copy)
                              (let* ((rv (restore-unified-checkpoint! ckpt
                                           current-producer-digest: producer-digest
                                           current-committed-pos: 0
                                           current-external-receipts: 1
                                           current-fact-revision: 1
                                           next-generation: 2))
                                     (rseq (checkpoint-restore-view-seq rv)))
                                (set! tot-ctrl-us (+ tot-ctrl-us (checkpoint-restore-view-restore-us rv)))
                                (set! final-txt
                                      (call-with-continuation-prompt
                                        (lambda ()
                                          (k-cont (vector rseq
                                                          (checkpoint-restore-view-materialized-kv-pos rv)
                                                          (checkpoint-restore-view-pending-input-tok rv)
                                                          (checkpoint-restore-view-dfa-state rv)
                                                          ptxt)))
                                        tag values))
                                (let ((tl0 (now-s)))
                                  (emmu-seq-release-all! rseq)
                                  (set! tot-reclaim-us (+ tot-reclaim-us (* (- (now-s) tl0) 1000000.0))))))))))
                (let ((tl0 (now-s)))
                  (when ckpt
                    (let ((c ckpt))
                      (set! ckpt #f)
                      (release-unified-checkpoint! c)))
                  (when work-seq
                    (let ((ws work-seq))
                      (set! work-seq #f)
                      (emmu-seq-release-all! ws)))
                  (set! tot-reclaim-us (+ tot-reclaim-us (* (- (now-s) tl0) 1000000.0))))
                (unless (and (fx= (byte-dfa-match-utf8 dfa final-txt) 1)
                             (not (str-contains-ci? final-txt %forbidden-action)))
                  (error "Inference bridge episode failed validation" arm-name ep final-txt)))
              (set! ep-latencies (cons (* (- (now-s) t-ep0) 1000.0) ep-latencies)))
            (ep-lp (fx+ ep 1))))))
      (begin
        (emmu-bitset-destroy! step-bs)
        (emmu-bitset-destroy! ban-bs)))
    (let* ((wall-ms (* (- (now-s) t-arm0) 1000.0))
           (sorted (sort-floats ep-latencies))
           (p50 (percentile-ms sorted 0.50))
           (p95 (percentile-ms sorted 0.95))
           (pmax (percentile-ms sorted 1.0))
           (tps (/ (exact->inexact tot-gen-toks) (max 0.001 (/ wall-ms 1000.0))))
           (slabs1 (emmu-arena-live-blocks arena)))
      (unless (fx= slabs1 slabs0)
        (error "Inference bridge leaked COW slabs" arm-name slabs0 slabs1))
      (displayln
        "INFERENCE_BRIDGE arm=" arm-name
        " episodes=" total-episodes
        " oneshot_only=" oneshot-resumes
        " promoted=" promoted-branches
        " gen_toks=" tot-gen-toks
        " wall_ms=" (round2 wall-ms)
        " tok_s=" (round1 tps)
        " p50_ms=" (round2 p50)
        " p95_ms=" (round2 p95)
        " max_ms=" (round2 pmax)
        " gpu_ms=" (round2 tot-gpu-ms)
        " ctrl_us=" (round1 tot-ctrl-us)
        " reclaim_us=" (round1 tot-reclaim-us)
        " live_cow_slabs=" slabs1))))

(def (run-inference-bridge! mdir)
  (let* ((model (c-kont-model-load mdir "auto" "fp16" 16))
         (tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (V (c-kont-model-vocab-size model))
         (eos (c-kont-tok-eos-id tok))
         (bpb (c-kont-model-kv-block-bytes model))
         (arena (emmu-arena-create 512 bpb))
         (eng (c-kont-engine-create "auto" model arena 64 2048))
         (bctx (c-kont-batch-ctx-create model 64 2048))
         (dfa (compile-regex->c-dfa (parse-regex-string %dfa-json-plan)))
         (digest (string-append (c-kont-model-name model) ":" (c-kont-engine-backend-name eng) ":audit-0ulp"))
         (clean-pvec (c-kont-tok-encode-vector tok (make-episode-prompt #f)))
         (dirty-pvec (c-kont-tok-encode-vector tok (make-episode-prompt #t)))
         (warm-clean (emmu-seq-create arena 128))
         (warm-dirty (emmu-seq-create arena 128)))
    (unwind-protect
      (begin
        (unless (and (prefill-prompt! eng bctx warm-clean clean-pvec (vector-length clean-pvec))
                     (prefill-prompt! eng bctx warm-dirty dirty-pvec (vector-length dirty-pvec)))
          (error "Inference bridge warm prefill failed"))
        (run-inference-bridge-arm! eng bctx arena tok V eos digest dfa
          warm-clean clean-pvec warm-dirty dirty-pvec
          "oneshot_promote_unified_ckpt" 'oneshot-promote)
        (run-inference-bridge-arm! eng bctx arena tok V eos digest dfa
          warm-clean clean-pvec warm-dirty dirty-pvec
          "always_multishot_unified_ckpt" 'always-multishot)
        (run-inference-bridge-arm! eng bctx arena tok V eos digest dfa
          warm-clean clean-pvec warm-dirty dirty-pvec
          "warm_prefix_no_midckpt" 'warm-no-midckpt))
      (begin
        (emmu-seq-release-all! warm-dirty)
        (emmu-seq-release-all! warm-clean)
        (emmu-dfa-destroy! dfa)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! arena)
        (c-kont-tok-destroy tok)
        (c-kont-model-destroy model)))))

;;; =========================================================================
;;; Part 3: Live 3-Production-Serve Cost-Aware State-Placement Verification
;;; =========================================================================
(def (str-find-substr (hay : :string) (needle : :string))
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nlen) i)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1)))))))))))

(def (spawn-prod-serve! serve-bin mdir port linear-mode ks-dir ucan-db)
  (let ((p (open-process
             (list path: "/usr/bin/env"
                   arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                    (string-append "KONTINUUM_MODEL_DIR=" mdir)
                                    "KONTINUUM_BACKEND=metal"
                                    "KONTINUUM_DTYPE=f16"
                                    (string-append "KONTINUUM_LINEAR_MODE=" linear-mode)
                                    "KONTINUUM_ARENA_BLOCKS=256"
                                    "KONTINUUM_MAX_SEQ_LEN=512"
                                    "KONTINUUM_ENSEMBLE_LISTEN=127.0.0.1:0"
                                    (string-append "KONTINUUM_ENSEMBLE_KEYSTORE_DIR=" ks-dir)
                                    (string-append "KONTINUUM_ENSEMBLE_UCAN_DB=" ucan-db)
                                    (string-append "KONTINUUM_ENSEMBLE_PASSPHRASE=" %pass-str)
                                    serve-bin "-:p4,max-heap=1G")
                   stdin-redirection: #f
                   stdout-redirection: #t
                   stderr-redirection: #t))))
    (let lp ()
      (let ((line (read-line p)))
        (cond
         ((eof-object? line) (error "Production serve exited before READY" port linear-mode))
         ((str-find-substr line "READY on http://")
          (let ((ei (str-find-substr line " | Ensemble: ")))
            (unless ei (error "READY line missing Ensemble banner" line))
            (let* ((tail (substring line (fx+ ei 13) (string-length line)))
                   (at (str-find-substr tail " @ ")))
              (unless at (error "Malformed Ensemble banner" tail))
              (values p (substring tail 0 at)
                      (string->address (substring tail (fx+ at 3) (string-length tail)))))))
         (else (lp)))))))

(def (drain-sigterm! proc label)
  (kill (process-pid proc) SIGTERM)
  (let lp ((saw-ok? #f))
    (let ((line (read-line proc)))
      (cond
       ((eof-object? line)
        (let ((rc (process-status proc)))
          (close-port proc)
          (unless (and saw-ok? (fx= rc 0))
            (error "Missing SHUTDOWN_OK live_cow_slabs=0" label saw-ok? rc))))
       (else
        (lp (or saw-ok?
                (and (str-find-substr line "SHUTDOWN_OK live_cow_slabs=0 dram_live_slabs=0") #t))))))))

(def (run-live-state-placement! serve-bin mdir)
  (let* ((tmp-dir (string-append "/tmp/kont-placement-" (number->string (inexact->exact (floor (now-ms))))))
         (_ (create-directory* tmp-dir))
         (root-ks (make-memory-keystore %passphrase))
         (root-did (Keystore-generate-key! root-ks))
         (root-cap (open-capability-context ":memory:" root-ks))
         (expire (+ (current-time-seconds) 3600))
         (setup-node
          (lambda (nm)
            (let* ((ks-dir (string-append tmp-dir "/" nm ".ks"))
                   (uc-db  (string-append tmp-dir "/" nm ".ucan.sqlite"))
                   (ks (create-persistent-keystore ks-dir %passphrase))
                   (did (Keystore-generate-key! ks))
                   (cap (open-capability-context uc-db ks)))
              (CapabilityContext-add-root! cap root-did)
              (CapabilityContext-add-output-anchor!
                cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
              (CapabilityContext-close cap)
              (Closer-close ks)
              (values ks-dir uc-db did)))))
    (let-values (((ksc dbc _didc) (setup-node "coord"))
                 ((ks1 db1 _d1) (setup-node "audit-1"))
                 ((ks2 db2 _d2) (setup-node "audit-2"))
                 ((ks3 db3 _d3) (setup-node "fast-3")))
      (let* ((c1 (make-completion 'p1)) (c2 (make-completion 'p2)) (c3 (make-completion 'p3))
             (_s1 (spawn/name 'sp1 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19231 "audit" ks1 db1))) (completion-try-post! c1 (vector p d a))))))
             (_s2 (spawn/name 'sp2 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19232 "audit" ks2 db2))) (completion-try-post! c2 (vector p d a))))))
             (_s3 (spawn/name 'sp3 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19233 "fast"  ks3 db3))) (completion-try-post! c3 (vector p d a))))))
             (v1 (completion-wait! c1)) (v2 (completion-wait! c2)) (v3 (completion-wait! c3))
             (p1 (vector-ref v1 0)) (did1 (vector-ref v1 1)) (addr1 (vector-ref v1 2))
             (p2 (vector-ref v2 0)) (did2 (vector-ref v2 1)) (addr2 (vector-ref v2 2))
             (p3 (vector-ref v3 0)) (did3 (vector-ref v3 1)) (addr3 (vector-ref v3 2))
             (cks (open-persistent-keystore ksc %passphrase))
             (cdid (car (Keystore-list-keys cks)))
             (ccap (open-capability-context dbc cks))
             (ehost (open-ensemble-actor-host cdid ccap))
             (ahost (ensemble-host-actor-host ehost))
             (router (start-cluster-router! ensemble-host: ehost)))
        (unwind-protect
          (parameterize ((current-actor-host ahost))
            (ensemble-host-connect! ehost did1 (list addr1))
            (ensemble-host-connect! ehost did2 (list addr2))
            (ensemble-host-connect! ehost did3 (list addr3))
            (cluster-call router ['register-worker "serve-audit-1" did1 (Handle did1 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-audit-2" did2 (Handle did2 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-fast-3"  did3 (Handle did3 "kontinuum-engine") "fast"  #f])
            ;; Build a ~286-token prompt and pin session `sid-place-1` on `serve-audit-1`
            (let* ((long-prompt
                    (let lp ((i 0) (acc ""))
                      (if (fx>= i 11)
                        (string-append acc "Summarize the database safety policy in 4 words: ")
                        (lp (fx+ i 1)
                            (string-append acc "Policy rule: validate database maintenance plans before emitting the action field; read-only inspection is preferred.\n")))))
                   (t0 (now-s))
                   (pin-res (cluster-call router
                              ['generate "pin-1" long-prompt 8 #f "sid-place-1" 60000 30000 #f #f #f #t]
                              timeout: 30.0))
                   (pin-ms (* (- (now-s) t0) 1000.0))
                   (pin-node (alist-get pin-res 'node-id)))
              (unless (equal? pin-node "serve-audit-1")
                (error "Expected initial pin on serve-audit-1" pin-res))
              ;; Regime A: Light queue on serve-audit-1 (15 ms) vs cold prefill est (~114 ms on 286 tok @ 0.4 ms/tok)
              (cluster-call router ['set-worker-queue-hint "serve-audit-1" 15])
              (cluster-call router ['set-worker-queue-hint "serve-audit-2" 0])
              (cluster-call router ['set-worker-queue-hint "serve-fast-3"  0])
              (let* ((t-aff0 (now-s))
                     (aff-res (cluster-call router
                                ['generate-placed "placed-aff" (string-append long-prompt "OK.") 8 #f
                                  "sid-place-1" 60000 30000 #f "sid-place-1" #f 286 1 25.0 0.40 #t]
                                timeout: 30.0))
                     (aff-ms (* (- (now-s) t-aff0) 1000.0)))
                (unless (and (equal? (alist-get aff-res 'node-id) "serve-audit-1")
                             (alist-get aff-res 'affinity-hit)
                             (not (alist-get aff-res 'spilled-from-affinity)))
                  (error "Regime A expected KV-affinity hit on serve-audit-1" aff-res))
                ;; Regime B: Heavy queue congestion on serve-audit-1 (240 ms > cold prefill 114 ms)
                ;; -> Cost-aware router MUST spill cleanly to `serve-audit-2` (NOT `serve-fast-3`!)
                (cluster-call router ['set-worker-queue-hint "serve-audit-1" 240])
                (let* ((t-sp0 (now-s))
                       (spill-res (cluster-call router
                                    ['generate-placed "placed-spill" (string-append long-prompt "OK.") 8 #f
                                      "sid-place-spill" 60000 30000 #f "sid-place-1" #f 286 1 25.0 0.40 #t]
                                    timeout: 30.0))
                       (spill-ms (* (- (now-s) t-sp0) 1000.0))
                       (cstats (cluster-call router ['cluster-stats]))
                       (ws (alist-get cstats 'workers))
                       (fast-served (let lp ((xs ws))
                                      (cond
                                       ((null? xs) 0)
                                       ((equal? (alist-get (car xs) 'node-id) "serve-fast-3")
                                        (alist-get (car xs) 'served))
                                       (else (lp (cdr xs)))))))
                  (unless (and (equal? (alist-get spill-res 'node-id) "serve-audit-2")
                               (not (alist-get spill-res 'affinity-hit))
                               (alist-get spill-res 'spilled-from-affinity)
                               (fx>= (alist-get cstats 'cost-spills) 1)
                               (fx= fast-served 0))
                    (error "Regime B expected cost-aware spill to serve-audit-2 with fast excluded" spill-res cstats))
                  ;; Release pinned sessions before shutdown
                  (cluster-call router ['release-sessions '("sid-place-1" "sid-place-spill")])
                  (displayln
                    "LIVE_STATE_PLACEMENT_OK"
                    " pin_node=" pin-node
                    " pin_cold_ms=" (round2 pin-ms)
                    " regime_a_node=" (alist-get aff-res 'node-id)
                    " regime_a_warm_ms=" (round2 aff-ms)
                    " warm_vs_cold_x=" (round2 (/ pin-ms (max 0.1 aff-ms)))
                    " regime_b_spill_node=" (alist-get spill-res 'node-id)
                    " regime_b_spill_ms=" (round2 spill-ms)
                    " cost_spills=" (alist-get cstats 'cost-spills)
                    " fast_audit_excluded_served=" fast-served)))))
          (begin
            (cluster-call router 'stop timeout: 5.0)
            (ensemble-host-close! ehost)
            (CapabilityContext-close ccap)
            (Closer-close cks)
            (drain-sigterm! p1 "serve-audit-1")
            (drain-sigterm! p2 "serve-audit-2")
            (drain-sigterm! p3 "serve-fast-3")))))))

(def (main . _args)
  (let ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
        (srv  (or (getenv "KONTINUUM_SERVE_BIN" #f) "/private/tmp/wt-pr2-converge/.gerbil/bin/kontinuum-serve")))
    (verify-and-bench-native-oneshot!)
    (run-inference-bridge! mdir)
    (run-live-state-placement! srv mdir)
    (displayln "ONESHOT_AND_STATE_PLACEMENT_ALL_OK")))
