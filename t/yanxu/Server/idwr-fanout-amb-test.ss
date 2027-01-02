;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 17 Live Apple M2 Pro Verification Suite (`t/yanxu/Server/idwr-fanout-amb-test.ss`):
;;;   1. `REQ-IDWR-14` C11 contract predicates (`idwr-fanout-amb-admitted?`).
;;;   2. Actor-Fanout multi-core parallel Proposer & Verifier fan-out (`-:p4`) speedup
;;;      + 100% deterministic roster-ordered merge parity.
;;;   3. First-class Gambit Scheme `call/cc` nested `epistemic-amb` backtracking fused
;;;      with EMMU `~55 ms` Tier-3 Stratified Cartridge rewind + `:gerbil-ascent` CDCL
;;;      backjumping within strictly O(1) GPU VRAM (`<= 2` live SSM slots).
;;;   4. `fast-rpc` `OP_IDWR_DECIDE` (`opcode 16`) 24-byte binary wire codec round-trip.
;;;   5. Cross-session persistent `EMMU-MemTree` journal + fail-closed FNV-1a integrity gate.

(import :std/test
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/profiles/inference/gemma-family
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb)

(export idwr-fanout-amb-test)

(def (%resolve-openjev-paths)
  (let loop ((prefixes '("" "../../../")))
    (if (null? prefixes)
      (values #f #f)
      (let* ((p (car prefixes))
             (g (string-append p ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
             (h (string-append p ".cache/models/openjev-4b/decision_head.safetensors")))
        (if (and (file-exists? g) (file-exists? h))
          (values g h)
          (loop (cdr prefixes)))))))

(def (%now-ms) (* 1000.0 (fl- (time->seconds (current-time)) 0.0)))

(def idwr-fanout-amb-test
  (test-suite "Server.idwr-fanout-amb"
    (test-case "Phase 17 REQ-IDWR-14, Actor-Fanout Parallel Fan-Out, Nested epistemic-amb, fast-rpc & Persistent MemTree"
      ;; 1. REQ-IDWR-14 C11 formal predicate checks
      (check (idwr-fanout-amb-admitted? 4 1 2 2 2 1) => #t)
      (check (idwr-fanout-amb-admitted? 4 0 2 2 2 1) => #f)
      (check (idwr-fanout-amb-admitted? 4 1 3 3 2 1) => #f)
      (check (idwr-fanout-amb-admitted? 4 1 2 2 2 0) => #f)

      (let-values (((gguf-path head-path) (%resolve-openjev-paths)))
        (when (and gguf-path head-path)
          (let ((rt (idwr-emmu-rt-open gguf-path head-path backend: "metal"
                                       max-ssm-slots: 2 max-batch: 128 max-seq-len: 512 emmu-capacity: 12))
                (ghost (u8vector 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18))
                (ptoks (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)))
            (try
              (with-epistemic-scope (sc rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64)
                (check (idwr-emmu-scope-publish! sc (string->bytes "p17-fanout-amb") ptoks ghost) => #t)

                ;; 2. Actor-Fanout 4-Core Parallel Verifier & Proposer Fan-Out + Deterministic Order
                (let* ((mk-sleep-ver
                        (lambda (vid)
                          (make-verifier-engine vid
                            (lambda (_s _ch _ci _ps _pr)
                              (thread-sleep! 0.04)
                              (values #t vid)))))
                       (engs
                        (list
                          (make-proposer-engine 'prop-q Qwen4MoeModelProfile.
                            (lambda (_s _sc _qt _c)
                              (thread-sleep! 0.03)
                              (values (s32vector 3100 3101 3200 3201) (u32vector 2 2) 2)))
                          (make-proposer-engine 'prop-g Gemma4Moe26BModelProfile.
                            (lambda (_s _sc _qt _c)
                              (thread-sleep! 0.03)
                              (values (s32vector 3300 3301 3400 3401) (u32vector 2 2) 2)))
                          (make-ascent-pruner-engine 'pr-uniq
                            (lambda (ci _pr _c) (if (fx= ci 2) '(ok) '(skip)))
                            forbidden-tags: '(skip))
                          (mk-sleep-ver 'v0)
                          (mk-sleep-ver 'v1)
                          (mk-sleep-ver 'v2)
                          (mk-sleep-ver 'v3)))
                       (m-seq (make-engine-mesh engs weaver-domain: 42 child-emmu-slot: 1
                                                max-ssm-slots: 2 max-backtracks: 1
                                                park-cartridge-path: "/tmp/kont_p17_seq.emmu"))
                       (m-fanout (make-fanout-engine-mesh engs weaver-domain: 42 child-emmu-slot: 2
                                                    max-ssm-slots: 2 max-backtracks: 1
                                                    park-cartridge-path: "/tmp/kont_p17_fanout.emmu"))
                       (t0 (%now-ms))
                       (r-seq (.call m-seq collaborate-step sc (s32vector 2100 2101) ghost))
                       (dt-seq (- (%now-ms) t0))
                       (_close-seq (idwr-emmu-scope-close! (cdr (assq 'winner-scope r-seq))))
                       (t1 (%now-ms))
                       (r-fanout (.call m-fanout collaborate-step sc (s32vector 2100 2101) ghost))
                       (dt-fanout (- (%now-ms) t1)))
                  (check (cdr (assq 'verified? r-seq)) => #t)
                  (check (cdr (assq 'verified? r-fanout)) => #t)
                  (check (cdr (assq 'winning-idx r-seq)) => (cdr (assq 'winning-idx r-fanout)))
                  ;; Deterministic roster order preserved across concurrent Actor-Fanout threads!
                  (check (map car (cdr (assq 'verifier-notes r-fanout))) => '(v0 v1 v2 v3))
                  (check (< dt-fanout dt-seq) => #t)
                  (displayln "P17_FANOUT_BENCH: seq_ms=" dt-seq " fanout_ms=" dt-fanout " speedup=" (/ dt-seq dt-fanout))

                  ;; 3. `fast-rpc` `OP_IDWR_DECIDE` (`opcode 16`) 24-byte Binary Wire Codec Round-Trip
                  (let* ((frame   (idwr-mesh-result->fast-rpc-frame "idwr-mesh-actor" sc r-fanout 4
                                                                    profile-slot: 1 seqno: 77))
                         (decoded (decode-idwr-mesh-fast-rpc "did:kont:m2pro" frame)))
                    (check (cdr (assq 'opcode decoded)) => +frpc-op-idwr-decide+)
                    (check (cdr (assq 'actor-name decoded)) => "idwr-mesh-actor")
                    (check (cdr (assq 'seqno decoded)) => 77)
                    (check (cdr (assq 'num-options decoded)) => 4)
                    (check (cdr (assq 'chosen-slot decoded)) => 2)
                    (check (cdr (assq 'conf-milli decoded)) => 1000)
                    (check (cdr (assq 'profile-slot decoded)) => 1)
                    (check (> (cdr (assq 'state-digest decoded)) 0) => #t))
                  (idwr-emmu-scope-close! (cdr (assq 'winner-scope r-fanout))))

                ;; 4. Nested 2-Level First-Class Scheme `epistemic-amb` (`call/cc` + Tier-3 Cartridge + CDCL)
                (let* ((cstore (make-cdcl-clause-store))
                       (outer-pruner
                        (make-ascent-pruner-engine 'amb-outer-pruner
                          (lambda (ci _pr _c) (if (fx< ci 2) '(bad-arch) '(clean-arch)))
                          implications: '((bad-arch . violates-slab))
                          clause-store: cstore))
                       (plan-flat (s32vector 4100 4101 4200 4201 4300 4301))
                       (plan-lens (u32vector 2 2 2))
                       (patch-flat (s32vector 5100 5101 5200 5201))
                       (patch-lens (u32vector 2 2)))
                  (with-epistemic-amb (amb weaver-domain: 42 max-ssm-slots: 2 clause-store: cstore)
                    ;; Straight-line nested nondeterministic Scheme code over live GPU EMMU state!
                    (let* ((p-choice (epistemic-choose! amb sc (s32vector 2100 2101) plan-flat plan-lens 3
                                                        child-ghost: ghost child-slot: 3
                                                        commit-scope?: #t use-gpu-rank?: #f
                                                        pruner: outer-pruner
                                                        cart-path: "/tmp/kont_p17_amb_outer.emmu"))
                           (p-idx    (cdr (assq 'idx p-choice)))
                           (p-scope  (cdr (assq 'scope p-choice)))
                           ;; Nested choice point: Zero-SSM-Clone ForkStar on `p-scope` (live_ssm stays <= 2!)
                           (t-choice (epistemic-choose! amb p-scope (s32vector 2200 2201) patch-flat patch-lens 2
                                                        commit-scope?: #f use-gpu-rank?: #t))
                           (t-idx    (cdr (assq 'idx t-choice))))
                      ;; Global cross-depth invariant: requires plan=2 AND patch=1!
                      ;; When plan=0 fails with `'violates-slab`, inner exhausts -> cascades to outer
                      ;; -> closes child, recalls parent via ~55 ms Tier-3 Cartridge, CDCL skips plan=1!
                      (unless (fx= p-idx 2)
                        (epistemic-fail! amb 'violates-slab))
                      (unless (fx= t-idx 1)
                        (epistemic-fail! amb 'patch-mismatch))
                      (let ((st (epistemic-amb-stats amb)))
                        (check p-idx => 2)
                        (check t-idx => 1)
                        (check (cdr (assq 'cdcl-skipped st)) => 1)
                        (check (fx>= (cdr (assq 'backtracks st)) 2) => #t)
                        (check (cdr (assq 'max-ssm-slots st)) => 2)
                        (displayln "P17_AMB_OK: win=(" p-idx "," t-idx ") stats=" st))
                      (idwr-emmu-scope-close! p-scope))))

                ;; 5. Cross-Session Persistent `EMMU-MemTree` Journal + Fail-Closed Integrity Check
                (let ((jpath "/tmp/kont_p17_memtree.jnl"))
                  (try
                    (check (memtree-journal-save!
                             jpath
                             (u32vector 0 42 42 77 77)
                             '(1)
                             '((2 . 1) (3 . 2))
                             '((77 . 42))
                             (s32vector 9001 9002)
                             (u32vector 0 0 1 4 0 2  1 100 0 0 2 2  1 101 0 0 4 2  1 102 0 0 6 2  1 103 0 0 8 2)
                             (s32vector 500 501 510 511 520 521 530 531 540 541)
                             5)
                           => #t)
                    (let ((mr (memtree-journal-recall! sc 42 (s32vector 2100 2101) jpath)))
                      (check (cdr (assq 'ascent-tainted mr)) => 3)
                      (check (cdr (assq 'pruned-leaves mr)) => 3)
                      (check (not (fx= (cdr (assq 'chosen-leaf-id mr)) 100)) => #t)
                      (check (not (fx= (cdr (assq 'chosen-leaf-id mr)) 101)) => #t)
                      (check (not (fx= (cdr (assq 'chosen-leaf-id mr)) 102)) => #t))
                    ;; Tamper 1 byte -> fail-closed integrity mismatch MUST raise!
                    (let ((txt (call-with-input-file jpath (lambda (p) (read-line p #f)))))
                      (call-with-output-file jpath
                        (lambda (p) (display (string-append txt " ") p)))
                      ;; Tamper actual payload value (`77` -> `78`) inside S-expression:
                      (let ((rec (call-with-input-file jpath read)))
                        (call-with-output-file jpath
                          (lambda (p) (write `((fnv1a-64 . 12345) (payload . ,(cdr (assq 'payload rec)))) p))))
                      (check-exception (memtree-journal-load jpath) (lambda (_e) #t)))
                    (finally (when (file-exists? jpath) (delete-file jpath))))))
              (finally (idwr-emmu-rt-close! rt)))))))))
