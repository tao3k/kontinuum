;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Differential Conformance & Reverse-Thinking Attack-Replay Oracle
;;; bridging:
;;;   - Quint spec: `dev/proofs/quint/cold_boot_and_mmap_prefill_spec.qnt`
;;;   - Real SSOT policy: `std/algorithms/cold-boot-and-mmap-prefill-policy.ss`
;;;   - Real Metal C/ObjC actuator: `csrc/backends/metal/metal_device_actuator.m`
;;;
;;; Modes:
;;;   1. ITF batch replay:
;;;        gxi t/conformance/cold-boot-and-mmap-prefill-itf-conformance.ss <itf.json> ...
;;;   2. LeanPoo `attackReplays` live attack execution:
;;;        gxi t/conformance/cold-boot-and-mmap-prefill-itf-conformance.ss --replay-attack <attack.json>
;;;      Exits non-zero (1) when real production code REJECTS an adversarial attack
;;;      (`expectRejected: true`), and exits 0 when a defensive recovery trace passes
;;;      (`expectRejected: false`).

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        :gerbil/runtime/thread
        :tao3k/kontinuum/std/algorithms/cold-boot-and-mmap-prefill-policy)

(include "itf-harness.ss")

(def (jbool x) (eq? x #t))

(def (str-contains? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
      ((= nlen 0) #t)
      ((> nlen hlen) #f)
      (else
       (let lp ((i 0))
         (cond
           ((> (+ i nlen) hlen) #f)
           ((string=? (substring hay i (+ i nlen)) needle) #t)
           (else (lp (+ i 1)))))))))

(def (read-metal-actuator-source)
  (let ((p "csrc/backends/metal/metal_device_actuator.m"))
    (if (file-exists? p) (read-file-string p) "")))

;; Real C/ObjC code-bound compliance checks on `metal_device_actuator.m`:
;;   1. Must NOT disable sequential read-ahead (`F_RDAHEAD, 0`)
;;   2. Must NOT bind monolithic 16 GiB single-chunk `MTLBuffer` (`16ULL * 1024ULL * 1024ULL * 1024ULL`)
;;   3. Must slice MSL units > 16 KiB lazily (`src_len > 16384u`), NOT > 128 KiB (`src_len > 131072u`).
(def (metal-source-mmap-storm-blocked?)
  (let ((src (read-metal-actuator-source)))
    (and (> (string-length src) 0)
         (not (str-contains? src "F_RDAHEAD, 0"))
         (not (str-contains? src "16ULL * 1024ULL * 1024ULL * 1024ULL")))))

(def (metal-source-lazy-base-msl-enabled?)
  (let ((src (read-metal-actuator-source)))
    (and (> (string-length src) 0)
         (not (str-contains? src "src_len > 131072u"))
         (str-contains? src "src_len > 16384u"))))

(def (replay-itf-trace! path)
  (let* ((states         (read-itf-states path))
         (prev-mmap-seq  0)
         (prev-msl-seq   0)
         (prev-cache-seq 0)
         (prev-pack-seq  0)
         (prev-yield-seq 0))
    (let loop ((xs states) (idx 0))
      (unless (null? xs)
        (let* ((st        (car xs))
               (q-mseq    (jint (jref st "mmapSeq")))
               (q-lseq    (jint (jref st "mslSeq")))
               (q-cseq    (jint (jref st "cacheSeq")))
               (q-pseq    (jint (jref st "packSeq")))
               (q-yseq    (jint (jref st "yieldSeq"))))
          ;; Master Quint safety invariant counters must stay strictly zero
          (assert-eq! 'fault-storm-zero     (jint (jref st "faultStormCount")) 0)
          (assert-eq! 'eager-base-msl-zero  (jint (jref st "eagerBaseMslCount")) 0)
          (assert-eq! 'corrupt-cache-zero   (jint (jref st "corruptCacheHits")) 0)
          (assert-eq! 'turn1-stall-zero     (jint (jref st "turn1SyncPackStalls")) 0)
          (assert-eq! 'bg-contention-zero   (jint (jref st "bgIoContentionCount")) 0)

          (when (> q-mseq prev-mmap-seq)
            (let ((fmb (jint (jref st "lastFileMb")))
                  (amb (jint (jref st "lastAvailMb"))))
              (assert-eq! 'mmap-chunk-match
                          (metal-mmap-plan-chunk-mb fmb amb)
                          (jint (jref st "lastChunkMb")))
              (assert-eq! 'mmap-rda-match
                          (metal-mmap-readahead-enabled? fmb)
                          (jbool (jref st "lastReadahead")))))

          (when (> q-lseq prev-msl-seq)
            (let ((sb (jint (jref st "lastSrcBytes"))))
              (assert-eq! 'msl-lazy-match
                          (metal-msl-should-lazy-slice? sb)
                          (jbool (jref st "lastLazySliced")))))

          (when (> q-cseq prev-cache-seq)
            (let ((admitted
                    (artifact-cache-entry-admissible?
                      (jint (jref st "lastMagic"))
                      (jint (jref st "lastVersion"))
                      (jint (jref st "lastSrcSize"))
                      (jint (jref st "lastSrcMtime"))
                      (jint (jref st "lastStoredSize"))
                      (jint (jref st "lastStoredMtime"))
                      (jint (jref st "lastStoredCksum"))
                      (jint (jref st "lastComputedCksum"))
                      (jbool (jref st "lastDigestMatch")))))
              (assert-eq! 'cache-admit-match admitted (jbool (jref st "lastCacheAdmitted")))))

          (when (> q-pseq prev-pack-seq)
            (let ((allowed
                    (turn-allow-sync-arena-pack?
                      (jbool (jref st "lastIsWarm"))
                      (jint (jref st "activeTurns"))
                      (jint (jref st "lastAvailMb"))
                      (jint (jref st "lastPackMb"))
                      (jint (jref st "lastFloorMb")))))
              (assert-eq! 'pack-allow-match allowed (jbool (jref st "lastPackAllowed")))))

          (when (> q-yseq prev-yield-seq)
            (let ((yld
                    (bg-prefetch-should-yield?
                      (jint (jref st "activeTurns"))
                      (jint (jref st "lastAvailMb"))
                      (jint (jref st "lastFloorMb")))))
              (assert-eq! 'prefetch-yield-match yld (jbool (jref st "lastYielded")))))

          (set! prev-mmap-seq  q-mseq)
          (set! prev-msl-seq   q-lseq)
          (set! prev-cache-seq q-cseq)
          (set! prev-pack-seq  q-pseq)
          (set! prev-yield-seq q-yseq)
          (loop (cdr xs) (+ idx 1)))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (Boundary): exact threshold coverage kills 100% of boundary/operator mutants
  (assert-eq! 'chunk-zero      (metal-mmap-plan-chunk-mb 0 16384) 0)
  (assert-eq! 'chunk-neg       (metal-mmap-plan-chunk-mb -5 16384) 0)
  (assert-eq! 'chunk-small     (metal-mmap-plan-chunk-mb 32 16384) 32)
  (assert-eq! 'chunk-exact-64  (metal-mmap-plan-chunk-mb 64 16384) 64)
  (assert-eq! 'chunk-low-ram   (metal-mmap-plan-chunk-mb 16200 8191) 64)
  (assert-eq! 'chunk-mid-ram   (metal-mmap-plan-chunk-mb 16200 8192) 128)
  (assert-eq! 'chunk-mid-top   (metal-mmap-plan-chunk-mb 16200 12287) 128)
  (assert-eq! 'chunk-hi-ram    (metal-mmap-plan-chunk-mb 16200 12288) 256)
  (assert-eq! 'chunk-mid-file  (metal-mmap-plan-chunk-mb 180 16384) 180)
  (assert-eq! 'rda-zero        (metal-mmap-readahead-enabled? 0) #f)
  (assert-eq! 'rda-pos         (metal-mmap-readahead-enabled? 16200) #t)
  (assert-eq! 'msl-exact-16k   (metal-msl-should-lazy-slice? 16384) #f)
  (assert-eq! 'msl-above-16k   (metal-msl-should-lazy-slice? 16385) #t)
  (assert-eq! 'msl-base-74k    (metal-msl-should-lazy-slice? 73948) #t)
  (assert-eq! 'cache-valid     (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 11400000 1000 11400000 1000 777 777 #t) #t)
  (assert-eq! 'cache-bad-mag   (artifact-cache-entry-admissible? 0 1 11400000 1000 11400000 1000 777 777 #t) #f)
  (assert-eq! 'cache-bad-ver   (artifact-cache-entry-admissible? +artifact-cache-magic+ 2 11400000 1000 11400000 1000 777 777 #t) #f)
  (assert-eq! 'cache-zero-sz   (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 0 1000 0 1000 777 777 #t) #f)
  (assert-eq! 'cache-neg-mt    (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 100 -1 100 -1 777 777 #t) #f)
  (assert-eq! 'cache-sz-drift  (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 100 1000 99 1000 777 777 #t) #f)
  (assert-eq! 'cache-mt-drift  (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 100 1005 100 1000 777 777 #t) #f)
  (assert-eq! 'cache-ck-drift  (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 100 1000 100 1000 777 999 #t) #f)
  (assert-eq! 'cache-dg-drift  (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 100 1000 100 1000 777 777 #f) #f)
  (assert-eq! 'pack-warm-ok    (turn-allow-sync-arena-pack? #t 0 12700 2254 8192) #t)
  (assert-eq! 'pack-warm-edge  (turn-allow-sync-arena-pack? #t 0 12699 2254 8192) #f)
  (assert-eq! 'pack-turn1-no   (turn-allow-sync-arena-pack? #f 0 17069 2254 8192) #f)
  (assert-eq! 'pack-active-no  (turn-allow-sync-arena-pack? #t 1 17069 2254 8192) #f)
  (assert-eq! 'pack-zero-no    (turn-allow-sync-arena-pack? #t 0 17069 0 8192) #f)
  (assert-eq! 'pack-neg-fl-no  (turn-allow-sync-arena-pack? #t 0 17069 100 -1) #f)
  (assert-eq! 'yield-active    (bg-prefetch-should-yield? 1 17069 8192) #t)
  (assert-eq! 'yield-edge      (bg-prefetch-should-yield? 0 8704 8192) #t)
  (assert-eq! 'yield-headroom  (bg-prefetch-should-yield? 0 8705 8192) #f)
  (emit-refute-probe! "boundary" "cold-boot-and-mmap-prefill:chunk-lazy-cache-and-turn1-pack-bounds")

  ;; Probe 2 (Concurrency): 8-thread concurrent active-turn arrival preempts bg prefetch atomically
  (let* ((active-box (make-atomic-fxbox 0))
         (yielded-ok (make-atomic-fxbox 0))
         (ths (map (lambda (i)
                     (spawn (lambda ()
                              (if (= (modulo i 2) 0)
                                (begin
                                  (atomic-fxbox-fetch-add! active-box 1 (memory-order acquire-release))
                                  (when (bg-prefetch-should-yield?
                                          (atomic-fxbox-ref active-box (memory-order acquire))
                                          17069 8192)
                                    (atomic-fxbox-fetch-add! yielded-ok 1 (memory-order relaxed))))
                                (let ((cur (atomic-fxbox-ref active-box (memory-order acquire))))
                                  (when (not (turn-allow-sync-arena-pack? #f cur 17069 2254 8192))
                                    (atomic-fxbox-fetch-add! yielded-ok 1 (memory-order relaxed))))))))
                   '(0 1 2 3 4 5 6 7))))
    (for-each thread-join! ths)
    (assert-eq! 'concurrent-yield-and-turn1-guard (atomic-fxbox-ref yielded-ok (memory-order acquire)) 8))
  (emit-refute-probe! "concurrency" "cold-boot-and-mmap-prefill:concurrent-active-turn-preempts-prefetch"))

(def (replay-attack-json! path)
  (let* ((doc   (call-with-input-file path (lambda (p) (json->alist (read-json p)))))
         (aname (jref doc "attackName"))
         (steps (jref doc "steps"))
         (defensive? (string=? aname "defensive-cold-boot-recovery")))
    (if defensive?
      ;; Defensive recovery trace MUST pass every safety check and exit 0
      (let* ((s (car steps))
             (fmb (jint (jref s "fileMb")))
             (amb (jint (jref s "availMb")))
             (bmsl (jint (jref s "baseMslBytes")))
             (xmsl (jint (jref s "batchMslBytes")))
             (pmb (jint (jref s "packMb")))
             (flr (jint (jref s "floorMb")))
             (chk-c (jbool (jref s "checkMetalSource")))
             (ok (and (<= (metal-mmap-plan-chunk-mb fmb amb) +metal-mmap-max-chunk-mb+)
                      (metal-mmap-readahead-enabled? fmb)
                      (metal-msl-should-lazy-slice? bmsl)
                      (metal-msl-should-lazy-slice? xmsl)
                      (artifact-cache-entry-admissible? +artifact-cache-magic+ 1 11400000 1000 11400000 1000 777 777 #t)
                      (turn-allow-sync-arena-pack? #t 0 amb pmb flr)
                      (not (turn-allow-sync-arena-pack? #f 1 amb pmb flr))
                      (bg-prefetch-should-yield? 1 amb flr)
                      (or (not chk-c)
                          (and (metal-source-mmap-storm-blocked?)
                               (metal-source-lazy-base-msl-enabled?))))))
        (if ok
          (begin (displayln "[ATTACK-REPLAY-DEFENSIVE-OK] " aname) (exit 0))
          (begin (displayln "[ATTACK-REPLAY-DEFENSIVE-FAIL] " aname) (exit 1))))
      ;; Adversarial attack trace: if ALL attack steps are rejected -> exit 1 (ATTACK REJECTED!).
      ;; If ANY attack step succeeds -> exit 0 (LIVE BUG CAUGHT!).
      (let loop ((xs steps) (rejected-all? #t))
        (if (null? xs)
          (if rejected-all?
            (begin (displayln "[ATTACK-REJECTED] " aname) (exit 1))
            (begin (displayln "[ATTACK-SUCCEEDED-BUG-FOUND] " aname) (exit 0)))
          (let* ((s (car xs))
                 (act (jref s "action"))
                 (step-rejected?
                   (cond
                     ((string=? act "attemptMonolithicMmapNoReadahead")
                      (let* ((fmb (jint (jref s "fileMb")))
                             (amb (jint (jref s "availMb")))
                             (chk-c (jbool (jref s "checkMetalSource")))
                             (pol-blocks? (and (<= (metal-mmap-plan-chunk-mb fmb amb) +metal-mmap-max-chunk-mb+)
                                               (metal-mmap-readahead-enabled? fmb)))
                             (c-blocks? (or (not chk-c) (metal-source-mmap-storm-blocked?))))
                        (and pol-blocks? c-blocks?)))
                     ((string=? act "attemptEagerBaseMslCompile")
                      (let* ((sb (jint (jref s "srcBytes")))
                             (chk-c (jbool (jref s "checkMetalSource")))
                             (pol-blocks? (metal-msl-should-lazy-slice? sb))
                             (c-blocks? (or (not chk-c) (metal-source-lazy-base-msl-enabled?))))
                        (and pol-blocks? c-blocks?)))
                     ((string=? act "attemptCacheAdmit")
                      (not (artifact-cache-entry-admissible?
                             (jint (jref s "magic"))
                             (jint (jref s "version"))
                             (jint (jref s "srcSize"))
                             (jint (jref s "srcMtime"))
                             (jint (jref s "storedSize"))
                             (jint (jref s "storedMtime"))
                             (jint (jref s "storedCksum"))
                             (jint (jref s "computedCksum"))
                             (jbool (jref s "digestMatch")))))
                     ((string=? act "attemptTurn1SyncArenaPack")
                      (not (turn-allow-sync-arena-pack?
                             (jbool (jref s "isWarm"))
                             (jint (jref s "activeTurns"))
                             (jint (jref s "availMb"))
                             (jint (jref s "packMb"))
                             (jint (jref s "floorMb")))))
                     ((string=? act "attemptBgPrefetchContinueDuringActiveTurn")
                      (bg-prefetch-should-yield?
                        (jint (jref s "activeTurns"))
                        (jint (jref s "availMb"))
                        (jint (jref s "floorMb"))))
                     (else #f))))
            (loop (cdr xs) (and rejected-all? step-rejected?))))))))

(def (main . args)
  (if (and (pair? args) (string=? (car args) "--replay-attack") (pair? (cdr args)))
    (replay-attack-json! (cadr args))
    (run-itf-batch! args replay-itf-trace! run-adversarial-probes!)))
