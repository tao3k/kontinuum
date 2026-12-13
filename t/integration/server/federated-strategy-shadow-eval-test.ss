;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 27 Integration Suite (`federated-strategy-shadow-eval-test.ss`):
;;;   1. Live 2-Node Encrypted mTLS Federated Strategy Gossip & Shadow-Eval:
;;;      - Node A evolves & confirms a 5-lane strategy (`cooldown=5`, `reserve=6MiB`)
;;;        via `CadenceOrchestratorProto.` + pluggable `make-federated-gossip-stage`.
;;;      - Broadcasts the canonical FNV-64 sealed proposal over real encrypted mTLS
;;;        `ensemble-actor-host` (`publish-federated-strategy-over-mesh!`) to Node B's
;;;        `spawn-federated-strategy-gossip-actor!`.
;;;      - Node B's pluggable `make-federated-shadow-mutator` drains & shadow-evaluates
;;;        it, adopts `cooldown=5` & 5-lane weights onto Node B's live C11 substrate,
;;;        and verifies real Apple Silicon CPU & Metal `B=1 == B=4` 0-ULP parity!
;;;   2. Fail-Closed Byzantine Quarantine, Stale Rejection & Heterogeneous-Host Guard
;;;      (`FederatedEvolutionShadowSafety.lean` Theorems 1–3):
;;;      - Single-bit tampered FNV-64 digest -> rejected + quarantined.
;;;      - Stale peer epoch -> rejected fail-closed.
;;;      - Heterogeneous stricter Node C (`min-reserve = 12 MiB > 6 MiB`) -> rejected + quarantined.
;;;      - Poisoned high-tok/s peer strategy breaching Node B's custom `p99-sla-guard`
;;;        after shadow promotion -> automatic fail-closed rollback + taboo!
;;;   3. Idempotent `kontinuum-serve` Lifecycle Hosting (`FederatedEvolutionShadowSafety.lean` Thm 4):
;;;      - `install-live-cadence-orchestrator!` wires `register-live-wave-observer!` & `/metrics`,
;;;        counts live `live-pareto-kdt-observe-wave!` waves, and double
;;;        `shutdown-live-cadence-orchestrator!` clears all hooks idempotently with zero leaks.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/test
        :std/os/pid
        :std/string/utf8
        :std/net/address
        :std/sync/completion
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
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/reasoning/evolution/federated-strategy-gossip
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/bridge)

(export federated-strategy-shadow-eval-test)

(.def (FedFloor. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))
(.def (FedBranchA1. @ FedFloor.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a1 0 1 "gguf:l0e1")))
(.def (FedBranchB2. @ FedFloor.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b2 0 2 "gguf:l0e2")))
(.def (FedLeafB3. @ [FedBranchB2. FedBranchA1.])
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'leaf-b3 0 3 "gguf:l0e3")))

(def %p27-pass (string->utf8 "kontinuum-p27-fed-evo-pass"))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %p27-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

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
        (tensors '()) (seed 2727))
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
            '(("attn_norm.weight" (256) #t) ("ffn_norm.weight" (256) #t)
              ("attn_q.weight" (256 256) #f) ("attn_k.weight" (256 128) #f)
              ("attn_v.weight" (256 128) #f) ("attn_output.weight" (256 256) #f)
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

(def federated-strategy-shadow-eval-test
  (test-suite "Phase 27: Federated Strategy Gossip, Shadow-Eval Quarantine & Live Serve Lifecycle"
    (test-case "1. Fail-Closed Digest Integrity, Freshness, Heterogeneous Reserve & Quarantine"
      (let* ((mib  1048576)
             (s-ok (.mix (.o name: 'peer-win-5lane
                             lane-weights: '((amx-pretrans . 45) (spec-tree . 15)
                                             (cow-prefix . 15) (lookahead-ring . 10)
                                             (kv-paged . 15))
                             cooldown-epochs: 5
                             host-reserve-bytes: (* 6 mib)
                             predicted-tok-s: 5000
                             predicted-host-avail-bytes: (* 32 mib)
                             ulp0-clean?: #t)
                         OverclockStrategyCandidate.))
             (p-ok (seal-federated-strategy-proposal "node-a" 10 s-ok 5000))
             ;; Tamper single bit of FNV-64 digest -> MUST reject & quarantine!
             (p-tamper (make-federated-strategy-proposal
                         "node-a" 10 'tampered-strat
                         (federated-strategy-proposal-lane-weights p-ok)
                         5 (* 6 mib) 99999 #t
                         (bitwise-xor (federated-strategy-proposal-payload-fnv64 p-ok) 1)))
             (p-stale  (seal-federated-strategy-proposal "node-a" 2 s-ok 5000))
             (inb-b    (new-federated-strategy-inbox "node-b" 5))
             (inb-c    (new-federated-strategy-inbox "node-c" 5)))
        (check (verify-federated-strategy-proposal? p-ok) => #t)
        (check (verify-federated-strategy-proposal? p-tamper) => #f)
        (check (inbox-ingest-proposal! inb-b p-tamper) => #f)
        (check (hash-get (inbox-stats inb-b) "quarantine_count") => 1)
        ;; Stale proposal at epoch 2 vs now=10 (age 8 > 5) rejected fail-closed
        (check (inbox-ingest-proposal! inb-b p-stale) => #t)
        (check (null? (inbox-drain-admissible! inb-b 10 (* 4 mib) 1)) => #t)
        (check (hash-get (inbox-stats inb-b) "rejected_stale") => 1)
        ;; Heterogeneous Node C requires stricter `min-reserve = 12 MiB > 6 MiB` -> rejected + quarantined!
        (check (inbox-ingest-proposal! inb-c p-ok) => #t)
        (check (null? (inbox-drain-admissible! inb-c 10 (* 12 mib) 1)) => #t)
        (check (hash-get (inbox-stats inb-c) "quarantine_count") => 1)
        ;; Re-sending quarantined strategy to Node C is immediately blocked!
        (check (inbox-ingest-proposal! inb-c p-ok) => #f)))

    (test-case "2. Live 2-Node Encrypted mTLS Federated Gossip -> Shadow-Eval Adoption & Poison Rollback"
      (let* ((tmp-dir (path-expand (string-append "kont-p27-fed-" (number->string (getpid)))
                                   (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf    (path-expand "moe-p27.gguf" tmp-dir))
             (expire  (+ (current-time-seconds) 3600))
             (rks     (make-memory-keystore %p27-pass))
             (rdid    (Keystore-generate-key! rks))
             (rcap    (open-capability-context ":memory:" rks))
             (mib     1048576))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let-values (((_ak _ac a-did a-host) (%make-node-host rcap rdid expire))
                         ((_bk _bc b-did b-host) (%make-node-host rcap rdid expire)))
              (let* ((b-addr   (ensemble-host-listen! b-host (InetAddress localhost4 0)))
                     (b-inbox  (new-federated-strategy-inbox "node-b" 5))
                     (rx-win-c (make-completion 'p27-rx-win))
                     (rx-poi-c (make-completion 'p27-rx-poi))
                     (b-actor  (spawn-federated-strategy-gossip-actor!
                                 b-host "fed-strategy-gossip" b-inbox
                                 (lambda (prop ok?)
                                   (when ok?
                                     (cond
                                      ((eq? (federated-strategy-proposal-strategy-name prop) 'node-a-5lane-cd5)
                                       (completion-try-post! rx-win-c #t))
                                      ((eq? (federated-strategy-proposal-strategy-name prop) 'poisoned-high-p99)
                                       (completion-try-post! rx-poi-c #t)))))))
                     (_conn    (ensemble-host-connect! a-host b-did (list b-addr)))
                     (model-a  (c-kont-model-load gguf "gguf" "auto" 16))
                     (model-b  (c-kont-model-load gguf "gguf" "auto" 16))
                     (usable   (* 48 mib))
                     (reserve  (* 4 mib))
                     (h-avail  (* 36 mib))
                     (gov-a    (make-causal-ascent-governor-proto
                                 model-a FedLeafB3. usable reserve
                                 (lambda () (values h-avail 0)) 0 1 2))
                     (gov-b    (make-causal-ascent-governor-proto
                                 model-b FedLeafB3. usable reserve
                                 (lambda () (values h-avail 0)) 0 1 2 '() '()))
                     (orch-a   (make-default-cadence-orchestrator gov-a 2 #f #f))
                     (orch-b   (make-default-cadence-orchestrator gov-b 2 #f #f))
                     (h-a      (.@ gov-a handle))
                     (h-b      (.@ gov-b handle))
                     (ep-now   10))
                (dynamic-wind
                  void
                  (lambda ()
                    (check (.call gov-a .bootstrap-floor!) => 1)
                    (check (.call gov-b .bootstrap-floor!) => 1)
                    ;; Plug federated gossip stage onto Node A (ZERO edits to orchestrator!)
                    (.call orch-a .register-stage!
                           (make-federated-gossip-stage
                             gov-a "node-a"
                             (lambda (prop)
                               (publish-federated-strategy-over-mesh!
                                 a-host (list b-did) "fed-strategy-gossip" prop))
                             (lambda () ep-now) 1))
                    ;; Plug federated shadow-eval mutator + custom `p99-sla-guard` onto Node B!
                    (self-evolution-register-mutator!
                      (:- (.@ gov-b evo-controller) self-evolution-controller)
                      (make-federated-shadow-mutator b-inbox (lambda () ep-now)))
                    (self-evolution-register-guard!
                      (:- (.@ gov-b evo-controller) self-evolution-controller)
                      (.mix (.o name: 'p99-sla-guard
                                .allow?:
                                  (lambda (_w _b extra)
                                    (let ((p99 (and (hash-table? extra) (hash-get extra "p99_ms"))))
                                      (or (not (integer? p99)) (<= p99 35)))))
                            RegressionGuardProto.))
                    ;; Node A promotes & confirms 5-lane winning strategy -> auto-gossips over mTLS to Node B!
                    (let ((win-a (.mix (.o name: 'node-a-5lane-cd5
                                           lane-weights: '((amx-pretrans . 45) (spec-tree . 15)
                                                           (cow-prefix . 15) (lookahead-ring . 10)
                                                           (kv-paged . 15))
                                           cooldown-epochs: 5
                                           host-reserve-bytes: (* 6 mib)
                                           predicted-tok-s: 999999
                                           predicted-host-avail-bytes: h-avail
                                           ulp0-clean?: #t)
                                       OverclockStrategyCandidate.)))
                      (.call orch-a .observe-wave! 4 8000)
                      (.call orch-a .observe-wave! 4 8000 (list win-a))
                      (.call orch-a .observe-wave! 4 8000)
                      (.call orch-a .observe-wave! 4 8000))
                    ;; Wait for authenticated mTLS delivery onto Node B's inbox!
                    (check (completion-wait! rx-win-c) => #t)
                    ;; Node B shadow-evaluates & adopts Node A's 5-lane strategy onto live C11 handle!
                    (let ((ref-cpu (%run-b1-and-b4 "cpu" model-b 3))
                          (ref-mtl (and (fx= (c-kont-metal-available) 1)
                                        (%run-b1-and-b4 "metal" model-b 3))))
                      (.call orch-b .observe-wave! 4 10000 '() (hash ("p99_ms" 20)))
                      (let* ((f1  (.call orch-b .observe-wave! 4 10000 '() (hash ("p99_ms" 20))))
                             (r1  (cdr (assq 'self-evolution f1))))
                        (check (self-evolution-step-result-active-name r1) => 'node-a-5lane-cd5)
                        (check (c4-lazy-handle-cooldown-epochs h-b) => 5)
                        (check (.call gov-b .current-host-reserve) => (* 6 mib)))
                      ;; Confirm healthy post-adoption window on Node B
                      (.call orch-b .observe-wave! 4 9000 '() (hash ("p99_ms" 18)))
                      (let* ((f2 (.call orch-b .observe-wave! 4 9000 '() (hash ("p99_ms" 18))))
                             (r2 (cdr (assq 'self-evolution f2))))
                        (check (self-evolution-step-result-action r2) => 'promotion-confirmed))
                      ;; Verify real CPU & Metal B=1 == B=4 0-ULP parity on Node B after federated adoption!
                      (check (%run-b1-and-b4 "cpu" model-b 3) => ref-cpu)
                      (when (fx= (c-kont-metal-available) 1)
                        (check (%run-b1-and-b4 "metal" model-b 3) => ref-mtl))

                      ;; Now inject a POISONED peer strategy over mTLS claiming huge tok/s,
                      ;; which causes Node B's `p99_ms` SLA to breach after shadow adoption!
                      (let* ((poi-s (.mix (.o name: 'poisoned-high-p99
                                              cooldown-epochs: 9
                                              host-reserve-bytes: (* 6 mib)
                                              predicted-tok-s: 9999999
                                              predicted-host-avail-bytes: h-avail
                                              ulp0-clean?: #t)
                                          OverclockStrategyCandidate.))
                             (poi-p (seal-federated-strategy-proposal "node-a" ep-now poi-s 9999999)))
                        (publish-federated-strategy-over-mesh! a-host (list b-did) "fed-strategy-gossip" poi-p)
                        (check (completion-wait! rx-poi-c) => #t)
                        (.call orch-b .observe-wave! 4 9000 '() (hash ("p99_ms" 20)))
                        (.call orch-b .observe-wave! 4 9000 '() (hash ("p99_ms" 20)))
                        ;; Next window breaches custom `p99-sla-guard` (95 > 35) -> fail-closed rollback + taboo!
                        (.call orch-b .observe-wave! 4 8000 '() (hash ("p99_ms" 95)))
                        (let* ((f-rb (.call orch-b .observe-wave! 4 8000 '() (hash ("p99_ms" 95))))
                               (r-rb (cdr (assq 'self-evolution f-rb))))
                          (check (self-evolution-step-result-action r-rb) => 'regression-rollback)
                          (check (self-evolution-step-result-active-name r-rb) => 'node-a-5lane-cd5)
                          (check (c4-lazy-handle-cooldown-epochs h-b) => 5)))))
                  (lambda ()
                    (.call orch-a .shutdown!)
                    (.call orch-b .shutdown!)
                    (stop-federated-strategy-gossip-actor! b-actor)
                    (with-catch void (lambda () (ensemble-host-close! a-host)))
                    (with-catch void (lambda () (ensemble-host-close! b-host)))
                    (c4-lazy-handle-destroy! h-a)
                    (c4-lazy-handle-destroy! h-b)
                    (c-kont-model-destroy model-a)
                    (c-kont-model-destroy model-b))))))
          (lambda ()
            (with-catch void (lambda () (when (file-exists? gguf) (delete-file gguf))))
            (with-catch void (lambda () (delete-directory tmp-dir)))))))

    (test-case "3. Idempotent Serve Lifecycle Hosting & Zero-Leak Teardown (Lean 4 Thm 4)"
      (install-live-pareto-kdt-governor! "metal" #f)
      (dynamic-wind
        void
        (lambda ()
          (let ((orch (make-cadence-orchestrator #f (list (make-wave-meter-stage 'wave-meter)) #t)))
            (install-live-cadence-orchestrator! orch register-live-wave-observer!)
            (check (eq? (live-cadence-orchestrator) orch) => #t)
            (live-pareto-kdt-observe-wave! 4 8000)
            (live-pareto-kdt-observe-wave! 4 8000)
            (let* ((snap (current-overclock-telemetry-payload))
                   (wm   (hash-get (hash-get snap "stages") "wave-meter")))
              (check (hash-get snap "enabled") => #t)
              (check (hash-get snap "stage_count") => 1)
              (check (hash-get wm "total_waves") => 2))
            ;; Double idempotent teardown leaves zero dangling hooks!
            (shutdown-live-cadence-orchestrator!)
            (shutdown-live-cadence-orchestrator!)
            (check (live-cadence-orchestrator) => #f)
            (check (hash-get (current-overclock-telemetry-payload) "enabled") => #f)))
        (lambda ()
          (shutdown-live-cadence-orchestrator!)
          (shutdown-live-pareto-kdt-governor!))))))
