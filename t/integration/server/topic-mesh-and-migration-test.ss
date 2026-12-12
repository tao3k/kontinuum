;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Actor-Fanout Distributed Actor Mesh & Migration Suite
;;; (`REQ-ANIP-2`, `REQ-ANIP-4` partitioned remote mesh, `REQ-ANIP-5` MoE expert
;;; affinity, and `PortableCheckpointDescriptor` demand + `capture-kt` catch-up):
;;;   1. 4-node live binary `:std/actor` cluster router: partitioned `route-fact-retract`
;;;      (0 frames to unrelated nodes, opaque widening, unsubscribe, crash auto-evict).
;;;   2. 256-expert Qwen4-35B-A3B bitmap identities + `select-placement-expert`
;;;      co-routing + `Audit0ULP` fail-closed exclusion + wait-free affinity eviction.
;;;   3. 8-thread concurrent `topic-directory` subscribe/unsubscribe stress.
;;;   4. Cross-node `PortableCheckpointDescriptor` `demand` + `capture-kt` fail-closed
;;;      catch-up (clean, retracted, fresh-gen repair, barrier escalation, log overflow).
;;;   5. `enrich-continuation-actor-context` mark propagation across `:std/actor`.

(import :std/test
        :std/actor
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export topic-mesh-and-migration-test)

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

;; Lightweight binary `:std/actor` worker implementing `proto:/kontinuum-engine`
;; `['fact-retract roots auto-abort?]` against its own private `continuation-registry`.
(def (%spawn-mock-engine-node (nid : :string) (reg : continuation-registry) recv-counter)
  (let ((th (spawn/name (string->symbol (string-append "mock-" nid))
              (lambda ()
                (let loop ()
                  (<- protocol: proto:/kontinuum-engine
                      (['fact-retract roots auto-abort?]
                       (fx-counter-add! recv-counter 1)
                       (let-values (((decs imm mode)
                                     (registry-invalidate-facts-fast! reg roots (and auto-abort? #t))))
                         (--> `((mode . ,mode)
                                (affected-count . ,(length decs))
                                (immune-count . ,imm)
                                (kt-epoch . ,(registry-kt-epoch reg)))))
                       (loop))
                      (['watch-probe key]
                       (--> (registry-watches-fact? reg key))
                       (loop))
                      ('stop
                       (--> 'stopped))))))))
    (LocalActor th)))

(def (%mk-demand (keys : :list) (opaque? : :boolean := #f) (pos : :fixnum := 6))
  (make-frame-demand-descriptor
    keys opaque? 0 0 0 "d3" 1 '() (map (lambda (k) (cons k pos)) keys)))

(def (%mk-stub-cbs)
  (let ((st (make-fx-counter +CONT-STATE-PENDING+)))
    (values (lambda () (fx-counter-ref st))
            (lambda () (fx= (fx-counter-ref st) +CONT-STATE-PENDING+))
            (lambda () (fx= (fx-counter-cas! st +CONT-STATE-PENDING+ +CONT-STATE-ABORTED+)
                            +CONT-STATE-PENDING+)))))

(def (%mk-base-desc (rs : :list) (dp : :list) (op? : :boolean) (cap-kt : :fixnum)
                    (tool-floor : :fixnum := 0) (gen : :fixnum := 1))
  (make-portable-checkpoint-descriptor
    branch-id: "mig-d3" generation: gen origin-backend: "metal"
    state-kind: 'paged-kv materialized-kv-pos: 10 pending-input-tok: 7
    all-materialized-tokens: '(1 2 3 4 5 6 7 8 9 10) prompt-len: 6 prefix-gen-count: 4
    prefix-text: "ok" dfa-regex: ".*" dfa-state: 0
    sampler-seed: 0 sampler-step: 4 sampling-mode: 'greedy
    custody-mode: 'audit-0ulp linear-mode: "audit"
    producer-digest: "qwen4-test" kv-scope-key: "scope-1"
    fact-revision: 0 committed-output-pos: 0 external-receipt-count: 0
    tool-commit-floor: tool-floor
    frame-code-digest: "dig-1" frame-schema-epoch: 1
    demand-read-set: rs demand-dep-positions: dp
    demand-opaque-top?: op? capture-kt: cap-kt))

(def topic-mesh-and-migration-test
  (test-suite "Partitioned Topic Mesh, MoE Expert Affinity & Migration"

    ;; ------------------------------------------------------------------------
    ;; Case 1: 4-node live binary `:std/actor` partitioned fact-retract routing
    ;; ------------------------------------------------------------------------
    (test-case "4-node binary actor router routes retractions strictly to subscribed/opaque nodes"
      (let* ((regs (vector (make-parked-continuation-registry)
                           (make-parked-continuation-registry)
                           (make-parked-continuation-registry)
                           (make-parked-continuation-registry)))
             (cnts (vector (make-fx-counter 0) (make-fx-counter 0)
                           (make-fx-counter 0) (make-fx-counter 0)))
             (peers (vector (%spawn-mock-engine-node "node-0" (vector-ref regs 0) (vector-ref cnts 0))
                            (%spawn-mock-engine-node "node-1" (vector-ref regs 1) (vector-ref cnts 1))
                            (%spawn-mock-engine-node "node-2" (vector-ref regs 2) (vector-ref cnts 2))
                            (%spawn-mock-engine-node "node-3" (vector-ref regs 3) (vector-ref cnts 3))))
             (router (start-cluster-router!)))
        (unwind-protect
          (begin
            (let lp ((i 0))
              (when (fx< i 4)
                (let ((nid (string-append "node-" (number->string i))))
                  (cluster-call router ['register-worker nid (string-append "did:" nid)
                                        (vector-ref peers i) "audit" #t]))
                (lp (fx+ i 1))))
            ;; Seed local registries & advertise partitioned topics.
            (let-values (((s0 i0 a0) (%mk-stub-cbs))
                         ((s1 i1 a1) (%mk-stub-cbs))
                         ((s2 i2 a2) (%mk-stub-cbs))
                         ((s3 i3 a3) (%mk-stub-cbs)))
              (registry-register! (vector-ref regs 0) 'b0 1 (%mk-demand '("FACT-A")) s0 i0 a0)
              (registry-register! (vector-ref regs 1) 'b1 1 (%mk-demand '("FACT-A" "FACT-B")) s1 i1 a1)
              (registry-register! (vector-ref regs 2) 'b2 1 (%mk-demand '("FACT-C")) s2 i2 a2)
              (registry-register! (vector-ref regs 3) 'b3 1 (%mk-demand '() #t) s3 i3 a3))
            (cluster-call router ['topic-subscribe "node-0" '("FACT-A") #f])
            (cluster-call router ['topic-subscribe "node-1" '("FACT-A" "FACT-B") #f])
            (cluster-call router ['topic-subscribe "node-2" '("FACT-C") #f])
            (cluster-call router ['topic-subscribe "node-3" '() #t])

            ;; Retract FACT-A -> MUST hit node-0, node-1, node-3 (opaque); node-2 gets 0 frames!
            (let ((r1 (cluster-call router ['route-fact-retract '("FACT-A") #f])))
              (check (%al r1 'routed-frames) => 3)
              (check (%al r1 'suppressed-frames) => 1)
              (check (fx-counter-ref (vector-ref cnts 0)) => 1)
              (check (fx-counter-ref (vector-ref cnts 1)) => 1)
              (check (fx-counter-ref (vector-ref cnts 2)) => 0)
              (check (fx-counter-ref (vector-ref cnts 3)) => 1))

            ;; Drop node-3 opaque subscription; retract FACT-B -> ONLY node-1 gets a frame (3 suppressed!).
            (cluster-call router ['topic-unsubscribe "node-3" '() #t])
            (let ((r2 (cluster-call router ['route-fact-retract '("FACT-B") #f])))
              (check (%al r2 'routed-frames) => 1)
              (check (%al r2 'suppressed-frames) => 3)
              (check (%al r2 'target-nodes) => '("node-1"))
              (check (fx-counter-ref (vector-ref cnts 0)) => 1)
              (check (fx-counter-ref (vector-ref cnts 1)) => 2)
              (check (fx-counter-ref (vector-ref cnts 2)) => 0)
              (check (fx-counter-ref (vector-ref cnts 3)) => 1))

            ;; Unwatched key -> 0 frames sent across entire 4-node cluster!
            (let ((r3 (cluster-call router ['route-fact-retract '("NEVER-SEEN") #f])))
              (check (%al r3 'routed-frames) => 0)
              (check (%al r3 'suppressed-frames) => 4))

            ;; Crash node-1 -> automatic topic eviction; retract FACT-B sends 0 frames!
            (cluster-call router ['mark-worker-down "node-1"])
            (let ((r4 (cluster-call router ['route-fact-retract '("FACT-B") #f])))
              (check (%al r4 'routed-frames) => 0)
              (check (%al r4 'healthy-workers) => 3)
              (check (fx-counter-ref (vector-ref cnts 1)) => 2))

            (let* ((cs (cluster-call router ['cluster-stats]))
                   (td (%al cs 'topic-directory '())))
              (check (%al td 'routed_frames_total) => 4)
              (check (%al td 'suppressed_frames_total) => 11)))
          (begin
            (cluster-call router 'stop)
            (let lp ((i 0))
              (when (fx< i 4)
                (engine-actor-call (vector-ref peers i) 'stop)
                (lp (fx+ i 1))))))))

    ;; ------------------------------------------------------------------------
    ;; Case 2: 256-expert bitmap identities + MoE affinity routing + Audit0ULP
    ;; ------------------------------------------------------------------------
    (test-case "256-expert bitmap identities, co-routing & Audit0ULP fail-closed"
      (let* ((req  (expert-bitmap-from-ids '(0 5 31 32 63 128 200 255) 256))
             (nA   (expert-bitmap-from-ids '(0 5 31 32 63 128 199 201) 256)) ;; 6 overlap, 2 cold
             (nB   (expert-bitmap-from-ids '(1 2 3 4 6 7 8 9) 256)))        ;; 0 overlap, 8 cold
        (check (u32vector-length req) => 8) ;; exact 32 bytes for E=256!
        (check (expert-bitmap->ids req) => '(0 5 31 32 63 128 200 255))
        (check (expert-bitmap-popcount req) => 8)
        (check (expert-bitmap-overlap req nA) => 6)
        (check (expert-bitmap-cold-misses req nA) => 2)
        (check (fx+ (expert-bitmap-overlap req nA) (expert-bitmap-cold-misses req nA)) => 8)
        (check (expert-bitmap-union-count req nA) => (fx+ (expert-bitmap-popcount nA) 2))
        (check (expert-bitmap-overlap req nB) => 0)
        (check (expert-bitmap-cold-misses req nB) => 8)
        (check (fl> (expert-bitmap-jaccard req nA) (expert-bitmap-jaccard req nB)) => #t))

      ;; Live router expert placement: `fast-0` has 8/8 warm experts, `audit-1` has 6/8, `audit-2` has 0/8.
      (let* ((c0 (make-fx-counter 0)) (c1 (make-fx-counter 0)) (c2 (make-fx-counter 0))
             (p0 (%spawn-mock-engine-node "fast-0" (make-parked-continuation-registry) c0))
             (p1 (%spawn-mock-engine-node "audit-1" (make-parked-continuation-registry) c1))
             (p2 (%spawn-mock-engine-node "audit-2" (make-parked-continuation-registry) c2))
             (router (start-cluster-router!)))
        (unwind-protect
          (begin
            (cluster-call router ['register-worker "fast-0" "did:f0" p0 "fast" #f])
            (cluster-call router ['register-worker "audit-1" "did:a1" p1 "audit" #t])
            (cluster-call router ['register-worker "audit-2" "did:a2" p2 "audit" #t])
            (cluster-call router ['publish-expert-bitmap "fast-0" '(0 5 31 32 63 128 200 255)])
            (cluster-call router ['publish-expert-bitmap "audit-1" '(0 5 31 32 63 128 199 201)])
            (cluster-call router ['publish-expert-bitmap "audit-2" '(1 2 3 4 6 7 8 9)])
            ;; Under `require-0ulp? = #t`, MUST exclude `fast-0` and pick warm `audit-1` over cold `audit-2`!
            (let ((sel (cluster-call router
                         ['select-placement-expert "s1" #f 128 1 2.0 0.05
                          '(0 5 31 32 63 128 200 255) 1.5 #t])))
              (check (%al sel 'node-id) => "audit-1")
              (check (%al sel 'warm-expert-overlap) => 6)
              (check (%al sel 'cold-expert-misses) => 2))
            ;; Under `require-0ulp? = #f`, `fast-0` wins with 0 cold misses.
            (let ((sel2 (cluster-call router
                          ['select-placement-expert "s2" #f 128 1 2.0 0.05
                           '(0 5 31 32 63 128 200 255) 1.5 #f])))
              (check (%al sel2 'node-id) => "fast-0")
              (check (%al sel2 'cold-expert-misses) => 0))
            ;; Wait-free affinity lookup & failover eviction.
            (cluster-call router ['affinity-put-fast "c4:pfx-99" "audit-1" 16])
            (let ((hit (cluster-call router ['affinity-lookup-fast "c4:pfx-99"])))
              (check (%al hit 'hit) => #t)
              (check (%al hit 'node-id) => "audit-1")
              (check (%al hit 'warm-blocks) => 16))
            (cluster-call router ['mark-worker-down "audit-1"])
            (let ((miss (cluster-call router ['affinity-lookup-fast "c4:pfx-99"])))
              (check (%al miss 'hit) => #f)))
          (begin
            (cluster-call router 'stop)
            (engine-actor-call p0 'stop)
            (engine-actor-call p1 'stop)
            (engine-actor-call p2 'stop)))))

    ;; ------------------------------------------------------------------------
    ;; Case 3: 8-thread concurrent topic-directory subscribe/unsubscribe stress
    ;; ------------------------------------------------------------------------
    (test-case "topic-directory 8-thread concurrent subscribe/unsubscribe zero leaks"
      (let* ((dir   (new-topic-directory 64))
             (start (make-fx-counter 0))
             (lost  (make-fx-counter 0)))
        (topic-directory-subscribe! dir "anchor" '("SHARED-T") #f)
        (let ((ths
               (let mk ((t 0) (acc '()))
                 (if (fx>= t 8)
                   acc
                   (let* ((nid (string-append "w-" (number->string t)))
                          (th  (make-thread
                                 (lambda ()
                                   (let spin ()
                                     (when (fx= (fx-counter-ref start) 0)
                                       (thread-yield!) (spin)))
                                   (let lp ((i 0))
                                     (when (fx< i 80)
                                       (topic-directory-subscribe! dir nid '("SHARED-T") #f)
                                       (unless (member "anchor" (topic-directory-targets dir '("SHARED-T")))
                                         (fx-counter-add! lost 1))
                                       (topic-directory-unsubscribe! dir nid '("SHARED-T") #f)
                                       (lp (fx+ i 1))))))))
                     (thread-start! th)
                     (mk (fx+ t 1) (cons th acc)))))))
          (fx-counter-set! start 1)
          (for-each thread-join! ths)
          (check (fx-counter-ref lost) => 0)
          (check (topic-directory-targets dir '("SHARED-T")) => '("anchor"))
          (topic-directory-remove-node! dir "anchor")
          (check (topic-directory-targets dir '("SHARED-T")) => '())
          (check (%al (topic-directory-stats dir) 'topic_keys_count) => 0))))

    ;; ------------------------------------------------------------------------
    ;; Case 4: Cross-node PortableCheckpoint demand + capture-kt catch-up
    ;; ------------------------------------------------------------------------
    (test-case "portable-checkpoint-validate demand + capture-kt fail-closed catch-up"
      (let ((reg (make-parked-continuation-registry)))
        ;; Retract FACT-OLD at kt=1 BEFORE capture (must NOT reject capture-kt=1!).
        (registry-invalidate-facts-fast! reg '("FACT-OLD"))
        (let ((d-clean (%mk-base-desc '("FACT-OLD" "FACT-X") '(("FACT-OLD" . 2) ("FACT-X" . 6)) #f 1 4 1)))
          (let-values (((ok r) (portable-checkpoint-validate
                                 d-clean target-registry: reg next-generation: 1)))
            (check ok => #t)
            (check r => 'ok))
          ;; Disjoint retraction at kt=2 still admitted!
          (registry-invalidate-facts-fast! reg '("FACT-OTHER"))
          (let-values (((ok r) (portable-checkpoint-validate
                                 d-clean target-registry: reg next-generation: 1)))
            (check ok => #t)
            (check r => 'ok))
          ;; Post-capture retraction of FACT-X (p_min=6 >= tool-floor=4):
          ;; rejected if next-gen <= gen, admitted for repair if next-gen > gen!
          (registry-invalidate-facts-fast! reg '("FACT-X"))
          (let-values (((ok r) (portable-checkpoint-validate
                                 d-clean target-registry: reg next-generation: 1)))
            (check ok => #f)
            (check r => 'migrated-demand-retracted))
          (let-values (((ok r) (portable-checkpoint-validate
                                 d-clean target-registry: reg next-generation: 2)))
            (check ok => #t)
            (check r => 'ok))
          ;; Barrier escalation: tool-commit-floor=8 > p_min=6 MUST fail closed even with next-gen=2!
          (let-values (((ok r) (portable-checkpoint-validate
                                 d-clean target-registry: reg
                                 current-tool-commit-floor: 8 next-generation: 2)))
            (check ok => #f)
            (check r => 'migrated-demand-barrier-escalated)))
        ;; Ring-log overflow (> 256 retractions) MUST fail closed!
        (let ((d-ov (%mk-base-desc '("FACT-SAFE") '(("FACT-SAFE" . 5)) #f 1 0 1)))
          (let-values (((ok r) (portable-checkpoint-validate
                                 d-ov retract-log-overflowed?: #t next-generation: 1)))
            (check ok => #f)
            (check r => 'migrated-demand-log-overflow)))))

    ;; ------------------------------------------------------------------------
    ;; Case 5: `enrich-continuation-actor-context` mark propagation
    ;; ------------------------------------------------------------------------
    (test-case "enrich-continuation-actor-context propagates epoch, kt & demand"
      (let* ((reg (make-parked-continuation-registry))
             (dem (%mk-demand '("FACT-CTX")))
             (seen #f))
        (registry-invalidate-facts-fast! reg '("SEED-1"))
        (with-continuation-registry reg
          (lambda ()
            (with-continuation-epoch 42
              (lambda ()
                (with-actor-context
                  (enrich-continuation-actor-context '((req-id . "r-ctx")) reg dem)
                  (lambda ()
                    (set! seen (list (actor-context-ref 'continuation-epoch)
                                     (actor-context-ref 'kt-epoch)
                                     (eq? (actor-context-ref 'continuation-demand) dem)))))))))
        (check seen => '(42 1 #t))))))
