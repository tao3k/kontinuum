;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/epistemic-arena.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena)

(include "conformance-funflow-runner.ss")

(def (%mk-u8 len fill)
  (make-u8vector len fill))

(def %p8-shared-arena
  (let ((a (emmu-arena-create-direct 16)))
    (emmu-publish-direct! a 0 (%mk-u8 32 7) (%mk-u8 16 11) 7 64 32768 1 100 200)
    (emmu-verify-milestone-direct! a 0)
    a))

(.def (RuntimeEmmuEpistemicArenaSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-epistemic-arena-safety"
  source-path:          "runtime/emmu-kv/epistemic-arena.ss"
  boundary-probe-id:    "runtime-emmu-epistemic-arena-safety:bounds"
  concurrency-probe-id: "runtime-emmu-epistemic-arena-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing & constants
    (cf-assert-true!  "sealed"    (epistemic-arena-sealed?))
    (cf-assert-true!  "facade"    (object? EpistemicArenaContract.))
    (cf-assert-eq!    "ph-free"   +emmu-direct-phase-free+ 0)
    (cf-assert-eq!    "ph-liq"    +emmu-direct-phase-liquid+ 2)
    (cf-assert-eq!    "ph-sym"    +emmu-direct-phase-symbolic+ 4)
    (cf-assert-eq!    "fl-pin"    +emmu-direct-flag-phys-pinned+ 1)
    (cf-assert-eq!    "fl-alive"  +emmu-direct-flag-dred-alive+ 2)
    (cf-assert-eq!    "fl-ver"    +emmu-direct-flag-verified+ 4)
    (cf-assert-eq!    "q-thr"     (.@ EpistemicArenaContract. quarantine-threshold) 2)

    ;; 2. Invalid capacity & invalid arena fail-closed
    (cf-assert-false! "cap-0"     (emmu-arena-create-direct 0))
    (cf-assert-false! "cap-neg"   (emmu-arena-create-direct -4))
    (cf-assert-false! "cap-ovr"   (emmu-arena-create-direct (+ (arithmetic-shift 1 22) 1)))
    (cf-assert-true!  "nil-cls"   (emmu-arena-closed-direct? #f))
    (cf-assert-eq!    "nil-disj"  (emmu-planes-disjoint-direct #f) 0)
    (cf-assert-eq!    "nil-quar"  (emmu-firewall-quarantined-direct #f) 1)

    ;; 3. Full lifecycle: create -> publish -> pcore read -> ghost scan -> pricing -> milestone -> escape -> recall -> cap suspend/resume -> routing sketch -> dred -> evict -> firewall -> free
    (let* ((a    (emmu-arena-create-direct 8))
           (h0   (%mk-u8 32 42))
           (hbad (%mk-u8 32 99))
           (g0   (%mk-u8 16 #x0F))
           (g1   (%mk-u8 16 #x0E))
           (gfar (%mk-u8 16 #xF0))
           (out-sp (make-u8vector 32 0))
           (out-m4 (make-u32vector 4 0))
           (out5   (make-u32vector 5 0))
           (cap3   (make-u32vector 3 0)))
      (cf-assert-true!  "a-ok"     (emmu-direct-arena? a))
      (cf-assert-false! "a-open"   (emmu-direct-arena-closed? a))
      (cf-assert-eq!    "disjoint" (emmu-planes-disjoint-direct a) 1)

      ;; Reject bad publish inputs
      (cf-assert-eq! "pub-neg-slot" (emmu-publish-direct! a -1 h0 g0 7 64 100 1 10 20) 0)
      (cf-assert-eq! "pub-oob-slot" (emmu-publish-direct! a 8  h0 g0 7 64 100 1 10 20) 0)
      (cf-assert-eq! "pub-dom0"     (emmu-publish-direct! a 0  h0 g0 0 64 100 1 10 20) 0)
      (cf-assert-eq! "pub-short-h"  (emmu-publish-direct! a 0  (%mk-u8 16 1) g0 7 64 100 1 10 20) 0)

      ;; Valid publish on slot 0 (domain 7) and slot 1 (domain 7, closer ghost sig)
      (let ((gen1 (emmu-publish-direct! a 0 h0 gfar 7 128 32768 1 10 20))
            (gen2 (emmu-publish-direct! a 1 h0 g0   7 256 16384 2 11 21)))
        (cf-assert-eq! "gen1" gen1 1)
        (cf-assert-eq! "gen2" gen2 2)

        ;; P-core lock-free seqlock read: matching domain succeeds, wrong domain fails
        (cf-assert-eq! "pcore-ok"    (emmu-pcore-read-direct a 1 7 4 out-sp out-m4) 1)
        (cf-assert-eq! "pcore-gen"   (u32vector-ref out-m4 0) 2)
        (cf-assert-eq! "pcore-dom"   (u32vector-ref out-m4 1) 7)
        (cf-assert-eq! "pcore-tok"   (u32vector-ref out-m4 2) 256)
        (cf-assert-eq! "pcore-rho"   (u32vector-ref out-m4 3) 16384)
        (cf-assert-eq! "pcore-sp0"   (u8vector-ref out-sp 0) 42)
        (cf-assert-eq! "pcore-xdom"  (emmu-pcore-read-direct a 1 8 4 out-sp out-m4) 0)
        (cf-assert-eq! "pcore-dom0"  (emmu-pcore-read-direct a 1 0 4 out-sp out-m4) 0)

        ;; Ghost-resonance 128-bit Hamming scan (g1 differs from g0 by 1 bit per byte = 16 bits, far from gfar)
        (cf-assert-eq! "ghost-bad-h" (emmu-ghost-scan-direct a g1 7 129 out5) 0)
        (cf-assert-eq! "ghost-ok"    (emmu-ghost-scan-direct a g1 7 32 out5) 1)
        (cf-assert-eq! "ghost-hit"   (u32vector-ref out5 0) 1)
        (cf-assert-eq! "ghost-slot"  (u32vector-ref out5 1) 1)
        (cf-assert-eq! "ghost-dist"  (u32vector-ref out5 2) 16)
        (cf-assert-eq! "ghost-gen"   (u32vector-ref out5 3) 2)
        (cf-assert-eq! "ghost-cap"   (u32vector-ref out5 4) 8)
        (cf-assert-eq! "ghost-xdom"  (emmu-ghost-scan-direct a g1 9 32 out5) 1)
        (cf-assert-eq! "ghost-miss"  (u32vector-ref out5 0) 0)

        ;; Pricing sweep rejects non-finite / negative, accepts valid
        (cf-assert-eq! "price-nan"   (emmu-pricing-sweep-direct! a 1 10 20 100 +nan.0 1.0) 0)
        (cf-assert-eq! "price-ok"    (emmu-pricing-sweep-direct! a 1 10 20 100 0.9 0.5) 1)
        (cf-assert-eq! "price-free"  (emmu-pricing-sweep-direct! a 5 10 20 100 0.9 0.5) 0)

        ;; Milestone -> Symbolic escape -> Deterministic recall
        (cf-assert-eq! "esc-pre-ver" (emmu-symbolic-escape-direct! a 1 1 555) 0)
        (cf-assert-eq! "ver-ok"      (emmu-verify-milestone-direct! a 1) 1)
        (cf-assert-eq! "esc-no-halt" (emmu-symbolic-escape-direct! a 1 0 555) 0)
        (cf-assert-eq! "esc-ok"      (emmu-symbolic-escape-direct! a 1 1 555) 1)
        (cf-assert-eq! "rec-bad-h"   (emmu-deterministic-recall-direct! a 1 hbad 777) 0)
        (cf-assert-eq! "rec-ok"      (emmu-deterministic-recall-direct! a 1 h0 777) 1)

        ;; SRFI-226 capability suspend / resume
        (cf-assert-eq! "cap-susp"    (emmu-cap-suspend-direct a 1 cap3) 1)
        (cf-assert-eq! "cap-s-slot"  (u32vector-ref cap3 0) 1)
        (cf-assert-eq! "cap-s-gen"   (u32vector-ref cap3 1) 2)
        (cf-assert-eq! "cap-s-dom"   (u32vector-ref cap3 2) 7)
        (cf-assert-eq! "cap-res-ok"  (emmu-cap-resume-direct a 1 2 7) +emmu-direct-phase-liquid+)
        (cf-assert-eq! "cap-res-bad" (emmu-cap-resume-direct a 1 999 7) -1)

        ;; Routing sketch bit recording
        (cf-assert-eq! "sk-hit-3"    (emmu-vm-record-hit-direct! a 1 3) 1)
        (cf-assert-eq! "sk-hit-67"   (emmu-vm-record-hit-direct! a 1 67) 1)
        (cf-assert-eq! "sk-val"      (emmu-arena-routing-sketch a 1) 8)

        ;; Escape-velocity orchestrator (without Super32 slab)
        (let ((pu (u32vector 7 1 1 1 1 4 1 2 2 2 10 20 100 20 10 100 50 0))
              (pf (f64vector 0.5 100.0 50.0))
              (ou (make-u32vector 14 0))
              (of (make-f64vector 3 0.0)))
          (cf-assert-eq! "ev-ok"    (emmu-escape-execute-direct! a #f g1 #f pu pf #f ou of) 1)
          (cf-assert-eq! "ev-adm"   (u32vector-ref ou 0) 1)
          (cf-assert-eq! "ev-fast"  (u32vector-ref ou 1) 1)
          (cf-assert-eq! "ev-canb"  (u32vector-ref ou 2) 1)
          (cf-assert-eq! "ev-cana"  (u32vector-ref ou 3) 1)
          (cf-assert-eq! "ev-elide" (u32vector-ref ou 5) 20)
          (cf-assert-eq! "ev-jump"  (u32vector-ref ou 6) 10)
          (cf-assert-eq! "ev-resid" (u32vector-ref ou 7) 70)
          (cf-assert-eq! "ev-pfbps" (u32vector-ref ou 8) 5000)
          (cf-assert-eq! "ev-met"   (u32vector-ref ou 12) 1)
          (cf-assert-eq! "ev-ghost" (u32vector-ref ou 13) 1)
          (f64vector-set! pf 2 1000000.0)
          (cf-assert-eq! "ev-ok2"   (emmu-escape-execute-direct! a #f g1 #f pu pf #f ou of) 1)
          (cf-assert-eq! "ev-met0"  (u32vector-ref ou 12) 0))

        ;; Firewall quarantine after 2 consecutive rollbacks blocks symbolic escape
        (cf-assert-eq! "fw-q0"       (emmu-firewall-quarantined-direct a) 0)
        (cf-assert-eq! "fw-rb1"      (emmu-firewall-rollback-direct! a) 0)
        (cf-assert-eq! "fw-rb2"      (emmu-firewall-rollback-direct! a) 1)
        (cf-assert-eq! "fw-q1"       (emmu-firewall-quarantined-direct a) 1)
        (cf-assert-eq! "esc-quar"    (emmu-symbolic-escape-direct! a 1 1 888) 0)
        (cf-assert-eq! "fw-rst"      (emmu-firewall-reset-direct! a) 1)
        (cf-assert-eq! "fw-q0b"      (emmu-firewall-quarantined-direct a) 0)

        ;; DRed invalidation & eviction scrub Plane-A
        (cf-assert-eq! "dred-ok"     (emmu-dred-invalidate-direct! a 0 5) 1)
        (cf-assert-eq! "dred-read0"  (emmu-pcore-read-direct a 0 7 4 out-sp out-m4) 0)
        (cf-assert-eq! "evict-ok"    (emmu-evict-slot-direct! a 1) 1)
        (cf-assert-eq! "evict-read0" (emmu-pcore-read-direct a 1 7 4 out-sp out-m4) 0)

        ;; Close fence blocks all subsequent writes & reads
        (emmu-arena-free-direct! a)
        (cf-assert-true! "a-closed"  (emmu-arena-closed-direct? a))
        (cf-assert-eq!   "pub-cls"   (emmu-publish-direct! a 2 h0 g0 7 64 100 1 10 20) 0)
        (cf-assert-eq!   "quar-cls"  (emmu-firewall-quarantined-direct a) 1)
        (cf-assert-eq!   "rst-cls"   (emmu-firewall-reset-direct! a) 0))))

  worker-step!:
  (lambda (_ctx _wid iter)
    (let ((out-sp (make-u8vector 32 0))
          (out-m4 (make-u32vector 4 0))
          (out5   (make-u32vector 5 0))
          (qg     (%mk-u8 16 11)))
      (cf-assert-true! "p8-sealed" (epistemic-arena-sealed?))
      (cf-assert-eq!   "p8-read"   (emmu-pcore-read-direct %p8-shared-arena 0 7 4 out-sp out-m4) 1)
      (cf-assert-eq!   "p8-xdom"   (emmu-pcore-read-direct %p8-shared-arena 0 9 4 out-sp out-m4) 0)
      (cf-assert-eq!   "p8-ghost"  (emmu-ghost-scan-direct %p8-shared-arena qg 7 0 out5) 1)
      (cf-assert-eq!   "p8-ghit"   (u32vector-ref out5 0) 1)
      (cf-assert-eq!   "p8-cap"    (emmu-cap-resume-direct %p8-shared-arena 0 1 7)
                       +emmu-direct-phase-liquid+)
      (when (fx= (fxmodulo iter 4) 0)
        (cf-assert-eq! "p8-disj" (emmu-planes-disjoint-direct %p8-shared-arena) 1))))

  check-state!:
  (lambda (st tag)
    (let ((cap   (cf-st-get st "capacity" 0))
          (gh    (cf-st-get st "ghostMaxHamming" 0))
          (xdom  (cf-st-get st "crossDomainReadLeak" #f))
          (cbyp  (cf-st-get st "closedWriteBypass" #f))
          (seal  (cf-st-get st "contractSealed" #f))
          (unsf  (cf-st-get st "unsafeObserved" #f)))
      (cf-assert-true!  (string-append tag ":cap")   (and (fixnum? cap) (fx> cap 0) (fx<= cap 4194304)))
      (cf-assert-eq!    (string-append tag ":ghost") gh 128)
      (cf-assert-false! (string-append tag ":xdom")  xdom)
      (cf-assert-false! (string-append tag ":cbyp")  cbyp)
      (cf-assert-true!  (string-append tag ":seal")  seal)
      (cf-assert-false! (string-append tag ":unsf")  unsf))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuEpistemicArenaSafetySpec. args))
