;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: Live Embedded `:gerbil-ascent` Semi-Naive
;;; Datalog C4 Graph-KV Engine (`compiler/stratum-graph-kv/ascent-engine.ss` +
;;; `runtime/emmu-kv/features/kv-tiering-projection/graph-kv-serve.ss`).

(import :std/test
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session)

(export ascent-c4-live-test)

(def ascent-c4-live-test
  (test-suite "Live Embedded :gerbil-ascent Datalog inside server/graph-kv-serve"

    (test-case "Live Datalog computes transitive invalidation, stratified-negation PIC, dead overrides & cross-session Spine peers"
      (let* ((st (create-graph-kv-store))
             (sc (default-kv-scope "1:0:1:16"))
             (spine-body (make-string 160 #\R))
             ;; Session A: Spine + coupled dependency chain + independent Stratum-3 PIC node + superseded override
             (g-a (hash ("session_id" "sess-alpha")
                        ("root_id" "root-a")
                        ("auto_rebase" #f)
                        ("nodes"
                         (list
                           (hash ("id" "sp0") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" spine-body))
                           (hash ("id" "f0")  ("version" 1) ("stratum" 2) ("suffix" #f) ("parents" '("sp0")) ("payload" "fact-base"))
                           (hash ("id" "d1")  ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("f0")) ("deps" '("f0")) ("payload" "derived-1"))
                           (hash ("id" "d2")  ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("d1")) ("deps" '("d1")) ("payload" "derived-2"))
                           (hash ("id" "old-doc") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp0")) ("payload" "v1"))
                           (hash ("id" "new-doc") ("version" 2) ("stratum" 3) ("suffix" #f) ("parents" '("old-doc")) ("supersedes" "old-doc") ("payload" "v2"))
                           (hash ("id" "pic-leaf") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp0")) ("payload" "independent-chunk"))
                           (hash ("id" "root-a") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("d2" "new-doc" "pic-leaf")) ("payload" "query-a")))))))
        (let-values (((_p1 r1) (graph-kv-compile-request! st g-a 1 "1:0:1:16" #t '() sc)))
          (let ((ad (hash-ref r1 "ascent_datalog")))
            (check (hash-ref ad "engine") => "gerbil-ascent-semi-naive")
            (check (hash-ref ad "cycle_free") => #t)
            (check (> (hash-ref ad "edb_facts") 10) => #t)
            ;; `pic-leaf` & `root-a` are uncoupled Stratum-3 non-suffix nodes -> admitted by stratified negation
            (check (and (member "pic-leaf" (hash-ref r1 "pic_eligible_nodes")) #t) => #t)
            ;; `d1`, `d2`, `old-doc`, `new-doc`, `sp0`, `f0` are coupled or stratum <= 2 -> excluded from PIC
            (check (member "d1" (hash-ref r1 "pic_eligible_nodes")) => #f)
            (check (member "d2" (hash-ref r1 "pic_eligible_nodes")) => #f)
            (check (member "old-doc" (hash-ref r1 "pic_eligible_nodes")) => #f)
            (check (member "sp0" (hash-ref r1 "pic_eligible_nodes")) => #f)
            ;; Dead override detected in active view
            (check (hash-ref ad "dead_override_nodes") => '("old-doc"))
            (check (hash-ref ad "shared_spine_peers") => '())))

        ;; Turn 2 on Session A: mutate `f0` -> Datalog transitively invalidates `f0`, `d1`, `d2` (NOT `pic-leaf`!)
        (let ((g-a-mut (hash ("session_id" "sess-alpha")
                             ("root_id" "root-a")
                             ("mutated_ids" '("f0"))
                             ("nodes" '()))))
          (let-values (((_p2 r2) (graph-kv-compile-request! st g-a-mut 1 "1:0:1:16" #t '() sc)))
            (let ((invs (hash-ref r2 "invalidated_nodes"))
                  (ad (hash-ref r2 "ascent_datalog")))
              (check (and (member "f0" invs) (member "d1" invs) (member "d2" invs) #t) => #t)
              (check (member "pic-leaf" invs) => #f)
              (check (hash-ref ad "invalidated_count") => 3))))

        ;; Session B with identical Spine in same `kv_scope` -> Datalog discovers `sess-alpha` as shared Spine peer!
        (let ((g-b (hash ("session_id" "sess-beta")
                         ("root_id" "root-b")
                         ("nodes"
                          (list
                            (hash ("id" "sp0") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" spine-body))
                            (hash ("id" "root-b") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp0")) ("payload" "query-b")))))))
          (let-values (((_p3 r3) (graph-kv-compile-request! st g-b 1 "1:0:1:16" #t '() sc)))
            (let ((ad (hash-ref r3 "ascent_datalog")))
              (check (hash-ref ad "shared_spine_peers") => '("sess-alpha")))))

        ;; Session C in a DIFFERENT tenant `kv_scope` -> ZERO cross-tenant Spine sharing discovered!
        (let ((sc-other (parse-kv-scope (hash ("kv_scope" (hash ("domain" "tenant-b") ("principal" "user-b")))) "1:0:1:16"))
              (g-c (hash ("session_id" "sess-gamma")
                         ("root_id" "root-c")
                         ("nodes"
                          (list
                            (hash ("id" "sp0") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" spine-body))
                            (hash ("id" "root-c") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp0")) ("payload" "query-c")))))))
          (let-values (((_p4 r4) (graph-kv-compile-request! st g-c 1 "1:0:1:16" #t '() sc-other)))
            (check (hash-ref (hash-ref r4 "ascent_datalog") "shared_spine_peers") => '())))

        ;; Live store stats surface Ascent Datalog telemetry
        (let ((stats (graph-kv-store-stats st)))
          (check (hash-ref stats "ascent_datalog_evals") => 4)
          (check (>= (hash-ref stats "ascent_pic_admitted_total") 4) => #t)
          (check (hash-ref stats "ascent_invalidated_total") => 3)
          (check (hash-ref stats "ascent_shared_spine_hits") => 1)
          (check (hash-ref stats "ascent_cycles_rejected") => 0))))

    (test-case "Live Datalog detects and rejects disconnected cyclic fragment fail-closed without deadlocking mutex"
      (let* ((st (create-graph-kv-store))
             (sc (default-kv-scope "1:0:1:16"))
             ;; Root `ok-root` is acyclic, while disconnected nodes `cyc-a <-> cyc-b` form a cycle in the table!
             (g-cyc (hash ("session_id" "sess-cyc")
                          ("root_id" "ok-root")
                          ("nodes"
                           (list
                             (hash ("id" "ok-root") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" "ok"))
                             (hash ("id" "cyc-a") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("cyc-b")) ("payload" "a"))
                             (hash ("id" "cyc-b") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("cyc-a")) ("payload" "b")))))))
        (check (with-catch (lambda (_e) #t)
                 (lambda () (graph-kv-compile-request! st g-cyc 1 "1:0:1:16" #t '() sc) #f))
               => #t)
        ;; Mutex cleanly unlocked & rejection recorded
        (check (hash-ref (graph-kv-store-stats st) "ascent_cycles_rejected") => 1)))))
