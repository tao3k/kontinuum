;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/epistemic_annihilation_config_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/epistemic-annihilation-config-safety-attack.json`
;;; directly to REAL production module
;;; `profiles/config/epistemic-annihilation.ss`.

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .o .@ .call)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/profiles/config/epistemic-annihilation)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (qpol-id->sym q)
  (cond
    ((fx= q 1) 'whitespace-punct)
    ((fx= q 2) 'strict-alnum)
    (else 'off)))

(def (replay-backward-attack-trace! root)
  (let ((steps (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st     (jref step "state"))
               (c-uns  (jint (jref st "unsafeAdmits")))
               (admits 0))
          ;; Attempt sub-floor cutoff 12000 (< 18020)
          (with-catch (lambda (_e) (void))
            (lambda ()
              (let ((p (.call EpistemicAnnihilationProfile. .extend
                              (.o super32-base-cutoff-milli: 12000))))
                (epistemic-annihilation-proto->desc p)
                (set! admits (fx+ admits 1)))))
          ;; Attempt disabling require-zero-ulp-annihilation
          (with-catch (lambda (_e) (void))
            (lambda ()
              (let ((p (.call EpistemicAnnihilationProfile. .extend
                              (.o require-zero-ulp-annihilation: #f))))
                (epistemic-annihilation-proto->desc p)
                (set! admits (fx+ admits 1)))))
          (assert-eq! 'attack-zero-unsafe-admits admits c-uns)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((states (jlist (jref root "states"))))
        (for-each
          (lambda (st)
            (let* ((act   (jstr st "lastAction"))
                   (s32   (jref st "super32Enabled"))
                   (cut   (jint (jref st "super32CutoffMilli")))
                   (sram  (jint (jref st "cpsSramBytes")))
                   (strm  (jint (jref st "mimoMaxStreams")))
                   (qpol  (jint (jref st "quotientPolicy")))
                   (qkl   (jint (jref st "quotientKlMilli")))
                   (kanon (jint (jref st "traceJitKAnon")))
                   (uns   (jint (jref st "unsafeAdmits"))))
              (when (string=? act "compose-layer")
                (let* ((p (.call EpistemicAnnihilationProfile. .extend
                                 (.o super32-enabled: s32
                                     super32-base-cutoff-milli: cut
                                     cps-sram-budget-bytes: sram
                                     mimo-max-coalesced-streams: strm
                                     quotient-policy: (qpol-id->sym qpol)
                                     quotient-kl-limit-milli: qkl
                                     trace-jit-min-distinct-sessions: kanon)))
                       (d (.call p .to-desc)))
                  (assert-eq! 'itf-desc-cutoff (epistemic-annihilation-desc-super32-base-cutoff-milli d) cut)
                  (assert-eq! 'itf-desc-sram (epistemic-annihilation-desc-cps-sram-budget-bytes d) sram)
                  (assert-eq! 'itf-desc-mimo (epistemic-annihilation-desc-mimo-max-coalesced-streams d) strm)
                  (assert-eq! 'itf-desc-qpol (epistemic-annihilation-desc-quotient-policy d) (qpol-id->sym qpol))
                  (assert-eq! 'itf-desc-kanon (epistemic-annihilation-desc-trace-jit-min-distinct-sessions d) kanon)
                  (assert-true! 'itf-desc-0ulp (epistemic-annihilation-desc-require-zero-ulp-annihilation d))))
              (assert-eq! 'itf-zero-unsafe-admits 0 uns)))
          states)))))

(def (probe-boundary-epistemic-annihilation-config!)
  ;; 1. Default profile, desc conversion, JSON roundtrip, and config domain metadata
  (let* ((d0 (.call EpistemicAnnihilationProfile. .to-desc))
         (j0 (.call EpistemicAnnihilationProfile. .to-json)))
    (assert-true! 'default-desc (epistemic-annihilation-desc? d0))
    (assert-true! 'default-json-ht (hash-table? j0))
    (assert-eq! 'default-cutoff (epistemic-annihilation-desc-super32-base-cutoff-milli d0) 18020)
    (assert-eq! 'default-sram (epistemic-annihilation-desc-cps-sram-budget-bytes d0) 24576)
    (assert-true! 'default-0ulp (epistemic-annihilation-desc-require-zero-ulp-annihilation d0))
    (assert-true! 'default-idem (epistemic-annihilation-desc-require-idempotent-quotient d0))
    (assert-eq! 'domain-id (.@ EpistemicAnnihilationConfigDomain. domain-id) 'epistemic-annihilation)
    (assert-true! 'cold-slots-sram (and (memq 'cps-sram-budget-bytes (.@ EpistemicAnnihilationConfigDomain. cold-slots)) #t))
    (assert-true! 'retired-naive (and (assq 'naive-fixed-cutoff-skip (.@ EpistemicAnnihilationConfigDomain. retired-slots)) #t)))

  ;; 2. Valid boundary extremes (lower and upper bounds of EVERY validated slot)
  (let* ((lo (.call EpistemicAnnihilationProfile. .extend
                    (.o super32-enabled: #t
                        super32-base-cutoff-milli: 18020
                        super32-envelope-capacity-blocks: 32
                        cps-ffn-enabled: #t
                        cps-sram-budget-bytes: 8192
                        mimo-enabled: #t
                        mimo-max-coalesced-streams: 1
                        quotient-policy: 'whitespace-punct
                        quotient-kl-limit-milli: 0
                        trace-jit-enabled: #t
                        trace-jit-anchor-window: 4
                        trace-jit-min-distinct-sessions: 2
                        trace-jit-max-entries: 16
                        trace-jit-max-candidates: 16)))
         (hi (.call EpistemicAnnihilationProfile. .extend
                    (.o super32-enabled: #t
                        super32-base-cutoff-milli: 60000
                        super32-envelope-capacity-blocks: 16384
                        cps-ffn-enabled: #t
                        cps-sram-budget-bytes: 65536
                        mimo-enabled: #t
                        mimo-max-coalesced-streams: 32
                        quotient-policy: 'strict-alnum
                        quotient-kl-limit-milli: 250
                        trace-jit-enabled: #t
                        trace-jit-anchor-window: 16
                        trace-jit-min-distinct-sessions: 64
                        trace-jit-max-entries: 4096
                        trace-jit-max-candidates: 4096))))
    (assert-true! 'lo-valid (epistemic-annihilation-desc? (epistemic-annihilation-proto->desc lo)))
    (assert-true! 'hi-valid (epistemic-annihilation-desc? (epistemic-annihilation-proto->desc hi))))

  ;; 3. Fail-closed rejection for EVERY single out-of-range or disabled-safety slot
  (for-each
    (lambda (bad-layer)
      (let ((raised? #f))
        (with-catch (lambda (_e) (set! raised? #t))
          (lambda ()
            (validate-epistemic-annihilation-proto!
              (.call EpistemicAnnihilationProfile. .extend bad-layer))))
        (assert-true! 'bad-config-rejected raised?)))
    (list
      (.o super32-enabled: 1)
      (.o super32-base-cutoff-milli: 18019)
      (.o super32-base-cutoff-milli: 60001)
      (.o super32-envelope-capacity-blocks: 31)
      (.o super32-envelope-capacity-blocks: 16385)
      (.o cps-ffn-enabled: 'yes)
      (.o cps-sram-budget-bytes: 8191)
      (.o cps-sram-budget-bytes: 65537)
      (.o mimo-enabled: 0)
      (.o mimo-max-coalesced-streams: 0)
      (.o mimo-max-coalesced-streams: 33)
      (.o mimo-freeze-eos-slots: #f)
      (.o quotient-policy: 'bogus)
      (.o quotient-kl-limit-milli: -1)
      (.o quotient-kl-limit-milli: 251)
      (.o trace-jit-enabled: "true")
      (.o trace-jit-anchor-window: 3)
      (.o trace-jit-anchor-window: 17)
      (.o trace-jit-min-distinct-sessions: 1)
      (.o trace-jit-min-distinct-sessions: 65)
      (.o trace-jit-max-entries: 15)
      (.o trace-jit-max-entries: 4097)
      (.o trace-jit-max-candidates: 15)
      (.o trace-jit-max-candidates: 4097)
      (.o require-zero-ulp-annihilation: #f)
      (.o require-idempotent-quotient: #f))))

(def (probe-concurrency-8thread-config-storm!)
  (let* ((errs (make-atomic-fxbox 0))
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 40)
                            (let* ((cut  (fx+ 18020 (fx* (fxmodulo (fx+ tid k) 10) 1000)))
                                   (sram (fx+ 8192 (fx* (fxmodulo (fx+ tid k) 8) 4096)))
                                   (p    (.call EpistemicAnnihilationProfile. .extend
                                                (.o super32-enabled: #t
                                                    super32-base-cutoff-milli: cut
                                                    cps-sram-budget-bytes: sram
                                                    quotient-policy: (qpol-id->sym (fxmodulo k 3)))))
                                   (d    (epistemic-annihilation-proto->desc p)))
                              (unless (and (fx= (epistemic-annihilation-desc-super32-base-cutoff-milli d) cut)
                                           (fx= (epistemic-annihilation-desc-cps-sram-budget-bytes d) sram)
                                           (epistemic-annihilation-desc-require-zero-ulp-annihilation d))
                                (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-ea-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi epistemic-annihilation-config-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-epistemic-annihilation-config!)
  (emit-refute-probe! "boundary" "epistemic-annihilation-config-safety:four-dim-envelope-and-mandatory-0ulp-bounds")
  (probe-concurrency-8thread-config-storm!)
  (emit-refute-probe! "concurrency" "epistemic-annihilation-config-safety:concurrent-8thread-layer-compose-storm"))
