;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Semantic POO Policy for Autonomous Single-CB Cold-Tail
;;; VPT Migration (Atomic Shadow-Bank Hot-Swap) & Decoupled Shared-Expert
;;; Multi-Tile Critical-Path DAG (`REQ-EMMU-72..73`,
;;; `runtime/oopp-prefill/vpt-migration-dag.ss`).
;;;
;;; Strictly platform-agnostic & zero closed-cardinality naming:
;;;   - Strictly decoupled from low-level FFI bridges and HTTP serving layers.
;;;   - Parameterized POO prototype slots (zero hardcoded numeric suffixes).

(import :clan/poo/object)

(export AutonomousColdMigrationPolicy.
        DecoupledSharedDagPolicy.
        plan-vpt-migration-dag)

(.def AutonomousColdMigrationPolicy.
  min-hot-floor: 8
  min-vpt-banks: 2
  src-dtype-symbol: 'q4-k
  dst-dtype-symbol: 'q2-emmu
  .admit-migration?:
    (lambda (pol n-experts n-hot-pinned bank-count req-q2-kib cap-kib audit-exact?)
      (and (not audit-exact?)
           (> n-experts 0) (<= n-experts 512)
           (>= n-hot-pinned (.@ pol min-hot-floor))
           (<= n-hot-pinned n-experts)
           (>= bank-count (.@ pol min-vpt-banks))
           (<= bank-count 8)
           (<= req-q2-kib cap-kib)))
  .shadow-bank-index:
    (lambda (active-bank bank-count)
      (if (< bank-count 2) 0 (modulo (+ active-bank 1) bank-count)))
  .migrate-expert?:
    (lambda (pol is-slc-hot? audit-exact? cur-dtype)
      (and (not is-slc-hot?)
           (not audit-exact?)
           (eq? cur-dtype (.@ pol src-dtype-symbol)))))

(.def DecoupledSharedDagPolicy.
  enable-decoupled-dag?: #t
  enable-multitile-shared?: #t
  multitile-min-batch: 129
  sh-sram-bytes: 15360
  half-core-sram-cap: 16384
  stage-rmsnorm: 0
  stage-router: 1
  stage-coalesce: 2
  stage-shared-gu: 2
  stage-shared-dn: 3
  stage-sparse-gu: 3
  stage-sparse-dn: 4
  stage-reduce: 5
  .dag-sound?:
    (lambda (pol)
      (let ((s-rms (.@ pol stage-rmsnorm))
            (s-rtr (.@ pol stage-router))
            (s-col (.@ pol stage-coalesce))
            (s-sgu (.@ pol stage-shared-gu))
            (s-sdn (.@ pol stage-shared-dn))
            (s-pgu (.@ pol stage-sparse-gu))
            (s-pdn (.@ pol stage-sparse-dn))
            (s-red (.@ pol stage-reduce)))
        (and (< s-rms s-rtr) (< s-rms s-sgu)
             (< s-rtr s-col) (< s-col s-pgu)
             (< s-pgu s-pdn) (< s-pdn s-red)
             (< s-sgu s-sdn) (< s-sdn s-red)
             (<= (.@ pol sh-sram-bytes) (.@ pol half-core-sram-cap))))))

(def (plan-vpt-migration-dag (n-experts : :fixnum)
                             (n-hot-pinned : :fixnum)
                             (active-vpt-bank : :fixnum)
                             (bank-count : :fixnum)
                             (req-q2-kib : :fixnum)
                             (cap-kib : :fixnum)
                             (batch-tokens : :fixnum)
                             (audit-exact? : :boolean)
                             (mig-pol AutonomousColdMigrationPolicy.)
                             (dag-pol DecoupledSharedDagPolicy.))
  (unless (.call DecoupledSharedDagPolicy. .dag-sound? dag-pol)
    (error "plan-vpt-migration-dag: invalid FFN DAG schedule"))
  (let* ((mig-ok? (.call AutonomousColdMigrationPolicy. .admit-migration?
                         mig-pol n-experts n-hot-pinned bank-count req-q2-kib cap-kib audit-exact?))
         (shadow  (.call AutonomousColdMigrationPolicy. .shadow-bank-index active-vpt-bank bank-count))
         (mt-sh?  (and (.@ dag-pol enable-multitile-shared?)
                       (>= batch-tokens (.@ dag-pol multitile-min-batch)))))
    (.o migration-admitted?: mig-ok?
        shadow-vpt-bank: shadow
        cold-experts-to-migrate: (if mig-ok? (- n-experts n-hot-pinned) 0)
        decoupled-shared-dag?: (.@ dag-pol enable-decoupled-dag?)
        multitile-shared-expert?: mt-sh?
        shared-dn-hidden-in-sparse-gu?: (= (.@ dag-pol stage-shared-dn) (.@ dag-pol stage-sparse-gu))
        sh-sram-bytes: (.@ dag-pol sh-sram-bytes))))
