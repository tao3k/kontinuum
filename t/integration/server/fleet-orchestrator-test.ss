;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/fleet-orchestrator.ss`: multi-actor Fleet creation,
;;; namespaced atomic effect isolation, auto-archival vs blocker-active
;;; protection, shared defeater & Stage A bi-temporal retraction propagation,
;;; sibling spawning, bounded hypothesis branch proposals, epoch-monotone
;;; archived actor reopening, inert audit capsules, and wire checkpoints.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/fleet-orchestrator)

(export fleet-orchestrator-test)

(def fleet-orchestrator-test
  (test-suite "Session-Free Multi-Actor Fleet Orchestrator & Atomic Effect Driver"
    (test-case "Validates schema, emits namespaced effects, and isolates per-actor receipts"
      (reset-fleet-orchestrator-state!)
      (let* ((facts (make-live-fact-store))
             (bad (hash ("fleet_orchestrator" (hash ("action" "not_a_fleet_op")))))
             (create-req
              (hash ("fleet_orchestrator"
                     (hash ("action" "create_fleet")
                           ("fleet_id" "fl-iso")
                           ("actors"
                            (list (hash ("task_id" "task-a")
                                        ("obligations"
                                         (list (hash ("obligation_id" "ob-a")
                                                     ("required_evidence_ids" '("ev-a")))))
                                        ("det_tasks"
                                         (list (hash ("task_id" "det-a")
                                                     ("obligation_id" "ob-a")
                                                     ("produces_evidence_id" "ev-a")))))
                                  (hash ("task_id" "task-b")
                                        ("obligations"
                                         (list (hash ("obligation_id" "ob-b")
                                                     ("required_evidence_ids" '("ev-b")))))
                                        ("det_tasks"
                                         (list (hash ("task_id" "det-b")
                                                     ("obligation_id" "ob-b")
                                                     ("produces_evidence_id" "ev-b")))))))))))
             (_ (check (string? (validate-fleet-orchestrator-request bad)) => #t))
             (_ (check (validate-fleet-orchestrator-request create-req) => #f))
             (r-create (evaluate-fleet-orchestrator! create-req facts 1 "1:0:1:16"))
             ;; Step 1: both actors emit namespaced cas-get effects
             (r-s1
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "step_fleet") ("fleet_id" "fl-iso"))))
                facts 1 "1:0:1:16"))
             (eff1 (hash-get (fleet-orch-res-receipt r-s1) "effects"))
             (eff-ids (map (lambda (e) (hash-get e "effect_id")) eff1))
             ;; Step 2: deliver cas-hit ONLY to task-a -> task-a settles & archives; task-b stays active
             (r-s2
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "step_fleet")
                             ("fleet_id" "fl-iso")
                             ("receipts"
                              (list (hash ("kind" "cas-hit")
                                          ("effect_id" "actor:task-a::cas-get:det-a")
                                          ("payload" "ok-a")))))))
                facts 1 "1:0:1:16"))
             (rc2 (fleet-orch-res-receipt r-s2))
             (fl2 (hash-get rc2 "fleet")))
        (check (fleet-orch-res-admitted? r-create) => #t)
        (check (if (member "actor:task-a::cas-get:det-a" eff-ids) #t #f) => #t)
        (check (if (member "actor:task-b::cas-get:det-b" eff-ids) #t #f) => #t)
        (check (hash-get rc2 "newly_archived_ids") => '("task-a"))
        (check (hash-get fl2 "archived_task_ids") => '("task-a"))
        (check (hash-get fl2 "active_task_ids") => '("task-b"))))

    (test-case "Propagates shared defeaters & Stage A retractions and blocks premature archival"
      (reset-fleet-orchestrator-state!)
      (let* ((facts (make-live-fact-store))
             (_ (evaluate-fleet-orchestrator!
                  (hash ("fleet_orchestrator"
                         (hash ("action" "create_fleet")
                               ("fleet_id" "fl-def")
                               ("actors"
                                (list (hash ("task_id" "t1")
                                            ("obligations"
                                             (list (hash ("obligation_id" "ob-1")
                                                         ("premise_ids" '("prem-shared"))
                                                         ("required_evidence_ids" '("ev-shared")))))
                                            ("evidence"
                                             (list (hash ("evidence_id" "ev-shared") ("payload" "live")))))
                                      (hash ("task_id" "t2")
                                            ("obligations"
                                             (list (hash ("obligation_id" "ob-2")
                                                         ("premise_ids" '("prem-shared")))))))))))
                  facts 1 "1:0:1:16"))
             ;; Shared defeater puts both actors into blocker-active detour
             (r-def
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "propagate_defeater")
                             ("fleet_id" "fl-def")
                             ("defeater_id" "def-shared-1")
                             ("shared_premise_id" "prem-shared"))))
                facts 1 "1:0:1:16"))
             ;; Retract ev-shared in Stage A fact-store before stepping
             (_ (fact-store-upsert! facts "ev-shared" #f #f "retracted" 10 10))
             (r-step
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "step_fleet") ("fleet_id" "fl-def"))))
                facts 1 "1:0:1:16"))
             (r-cap
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "export_audit_capsule") ("fleet_id" "fl-def"))))
                facts 1 "1:0:1:16"))
             (cap (hash-get (fleet-orch-res-receipt r-cap) "audit_capsule")))
        (check (fleet-orch-res-admitted? r-def) => #t)
        (check (hash-get (fleet-orch-res-receipt r-step) "newly_archived_ids") => '())
        (check (hash-get cap "active_actor_count") => 2)
        (check (hash-get cap "archived_actor_count") => 0)
        (check (>= (hash-get cap "total_active_defeaters") 2) => #t)
        (check (>= (hash-get cap "total_human_inbox_items") 3) => #t)
        (check (hash-get cap "favored_path_collapsed") => #f)
        (check (hash-get cap "authorizes_effect") => #f)
        (check (hash-get cap "runtime_executed") => #f)))

    (test-case "Supports sibling spawn, bounded hypothesis branches, epoch-clamped reopen, and wire round-trip"
      (reset-fleet-orchestrator-state!)
      (let* ((facts (make-live-fact-store))
             (_ (evaluate-fleet-orchestrator!
                  (hash ("fleet_orchestrator"
                         (hash ("action" "create_fleet")
                               ("fleet_id" "fl-life")
                               ("actors"
                                (list (hash ("task_id" "t-main")
                                            ("obligations"
                                             (list (hash ("obligation_id" "ob-m")
                                                         ("required_evidence_ids" '()))))
                                            ("competing_hypotheses"
                                             (list (hash ("hypothesis_id" "H1") ("claim" "Claim A"))
                                                   (hash ("hypothesis_id" "H2") ("claim" "Claim B"))))))))))
                  facts 1 "1:0:1:16"))
             ;; Propose a hypothesis branch and verify bounded limit rejection
             (r-hb1
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "propose_hypothesis_branch")
                             ("fleet_id" "fl-life")
                             ("task_id" "t-main")
                             ("branch_id" "hb-1")
                             ("question" "Compare H1 vs H2")
                             ("max_branches" 1))))
                facts 1 "1:0:1:16"))
             (r-hb2
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "propose_hypothesis_branch")
                             ("fleet_id" "fl-life")
                             ("task_id" "t-main")
                             ("branch_id" "hb-2")
                             ("question" "Exceeds max_branches=1")
                             ("max_branches" 1))))
                facts 1 "1:0:1:16"))
             ;; Spawn sibling task actor from t-main
             (r-sib
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "spawn_sibling")
                             ("fleet_id" "fl-life")
                             ("parent_task_id" "t-main")
                             ("sibling_task_id" "t-sib")
                             ("sibling_title" "Sibling Investigation"))))
                facts 1 "1:0:1:16"))
             ;; Step fleet to archive quiescent t-sib
             (r-arch
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "step_fleet") ("fleet_id" "fl-life"))))
                facts 1 "1:0:1:16"))
             ;; Peek archived t-sib, then reopen under live evolution epoch 5
             (r-peek
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "peek_archived")
                             ("fleet_id" "fl-life")
                             ("task_id" "t-sib"))))
                facts 5 "5:0:1:16"))
             (r-reopen
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "reopen_archived")
                             ("fleet_id" "fl-life")
                             ("task_id" "t-sib"))))
                facts 5 "5:0:1:16"))
             (reopen-actors (hash-get (hash-get (fleet-orch-res-receipt r-reopen) "fleet") "active_actors"))
             (sib-entry (let lp ((xs reopen-actors))
                          (cond ((null? xs) #f)
                                ((equal? (hash-get (car xs) "task_id") "t-sib") (car xs))
                                (else (lp (cdr xs))))))
             ;; Wire checkpoint & lossless restore under a fresh fleet_id
             (r-chk
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "checkpoint_wire") ("fleet_id" "fl-life"))))
                facts 5 "5:0:1:16"))
             (ws (hash-get (fleet-orch-res-receipt r-chk) "wire_string"))
             (r-rest
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "restore_wire")
                             ("fleet_id" "fl-restored")
                             ("wire_string" ws))))
                facts 5 "5:0:1:16"))
             (fl-rest (hash-get (fleet-orch-res-receipt r-rest) "fleet")))
        (check (fleet-orch-res-admitted? r-hb1) => #t)
        (check (fleet-orch-res-admitted? r-hb2) => #f)
        (check (fleet-orch-res-http-status r-hb2) => 409)
        (check (fleet-orch-res-admitted? r-sib) => #t)
        (check (if (member "t-sib" (hash-get (fleet-orch-res-receipt r-arch) "newly_archived_ids")) #t #f) => #t)
        (check (hash-get (hash-get (fleet-orch-res-receipt r-peek) "fleet") "peek_set") => '("t-sib"))
        (check (fleet-orch-res-admitted? r-reopen) => #t)
        (check (hash-table? sib-entry) => #t)
        (check (>= (hash-get sib-entry "fencing_epoch") 5) => #t)
        (check (> (hash-get sib-entry "cut") 1) => #t)
        (check (fleet-orch-res-admitted? r-rest) => #t)
        (check (if (member "t-sib" (hash-get fl-rest "active_task_ids")) #t #f) => #t)))

    (test-case "Bridges durable work snapshots and crash-recovery journal events into Fleet actors"
      (reset-fleet-orchestrator-state!)
      (let* ((facts (make-live-fact-store))
             ;; Ingest snapshot with unclosed crash attempt -> projects blocker-active and blocks archive
             (r-ing
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "ingest_work_snapshot")
                             ("fleet_id" "fl-rec")
                             ("task_id" "work-1")
                             ("root_id" "work-1")
                             ("root_status" "done")
                             ("unclosed_attempts" '("att-crash-1")))))
                facts 1 "1:0:1:16"))
             ;; Step while blocked -> cannot prematurely archive
             (r-blk-step
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "step_fleet") ("fleet_id" "fl-rec"))))
                facts 1 "1:0:1:16"))
             ;; Apply durable work-attempt-recovered event -> clears defeater & restores mainline
             (r-rec
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "apply_durable_event")
                             ("fleet_id" "fl-rec")
                             ("task_id" "work-1")
                             ("root_id" "work-1")
                             ("work_event_kind" "work-attempt-recovered")
                             ("attempt_id" "att-crash-1"))))
                facts 1 "1:0:1:16"))
             ;; Step after recovery -> settles cleanly & archives
             (r-done
              (evaluate-fleet-orchestrator!
                (hash ("fleet_orchestrator"
                       (hash ("action" "step_fleet") ("fleet_id" "fl-rec"))))
                facts 1 "1:0:1:16")))
        (check (fleet-orch-res-admitted? r-ing) => #t)
        (check (hash-get (fleet-orch-res-receipt r-ing) "blocker_active") => #t)
        (check (hash-get (fleet-orch-res-receipt r-ing) "root_defeaters_count") => 1)
        (check (hash-get (fleet-orch-res-receipt r-blk-step) "newly_archived_ids") => '())
        (check (fleet-orch-res-admitted? r-rec) => #t)
        (check (hash-get (fleet-orch-res-receipt r-rec) "translated_event_kind") => "human-approved")
        (check (hash-get (fleet-orch-res-receipt r-done) "newly_archived_ids") => '("work-1"))))))
