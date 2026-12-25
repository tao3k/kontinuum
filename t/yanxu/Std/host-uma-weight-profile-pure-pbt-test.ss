;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure & Hermetic branch-complete PBT for the Read-Only `mmap` Sparse-MoE
;;; Active Working-Set Estimator (`std/lease/host-uma-weight-profile.ss`).

(import :std/test
        (only-in :clan/poo/object .def .o .mix)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/lease/host-uma-weight-profile)

(export host-uma-weight-profile-pure-pbt-test)

(def (%put-u16-le v)
  (u8vector (bitwise-and v 255)
            (bitwise-and (arithmetic-shift v -8) 255)))

(def (%put-u32-le v)
  (u8vector (bitwise-and v 255)
            (bitwise-and (arithmetic-shift v -8) 255)
            (bitwise-and (arithmetic-shift v -16) 255)
            (bitwise-and (arithmetic-shift v -24) 255)))

(def (%put-u64-le v)
  (u8vector-append (%put-u32-le (bitwise-and v #xffffffff))
                   (%put-u32-le (arithmetic-shift v -32))))

(def (%put-str s)
  (let ((bs (string->bytes s)))
    (u8vector-append (%put-u64-le (u8vector-length bs)) bs)))

(def (%put-kv-str k s) (u8vector-append (%put-str k) (%put-u32-le 8) (%put-str s)))
(def (%put-kv-u32 k v) (u8vector-append (%put-str k) (%put-u32-le 4) (%put-u32-le v)))
(def (%put-kv-i32 k v) (u8vector-append (%put-str k) (%put-u32-le 5) (%put-u32-le v)))
(def (%put-kv-u64 k v) (u8vector-append (%put-str k) (%put-u32-le 10) (%put-u64-le v)))
(def (%put-kv-u16 k v) (u8vector-append (%put-str k) (%put-u32-le 2) (%put-u16-le v)))
(def (%put-kv-u8  k v) (u8vector-append (%put-str k) (%put-u32-le 0) (u8vector (bitwise-and v 255))))

(def (%mk-gguf kvs)
  (apply u8vector-append
         (u8vector 71 71 85 70)
         (%put-u32-le 3)
         (%put-u64-le 0)
         (%put-u64-le (length kvs))
         kvs))

(def host-uma-weight-profile-pure-pbt-test
  (test-suite "Host UMA Weight Profile Sparse-MoE Estimator Pure PBT"

    (test-case "host-uma-verified-sparse-moe? enforces all 7 fail-closed conjuncts"
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t 128 8) => #t)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t 2 1) => #t)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #f #t 128 8) => #f)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #f 128 8) => #f)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t 1 1) => #f)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t 128 0) => #f)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t 8 8) => #f)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t 8 9) => #f)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t "128" 8) => #f)
      (check (host-uma-verified-sparse-moe? HostUmaWeightResidencyEstimator. #t #t 128 "8") => #f))

    (test-case "host-uma-compute-weight-profile enforces UM-2a math, anti-spoof 25% floor, and clamping"
      (let ((p-g4    (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 128 8 "gemma4"))
            (p-pack  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #f 128 8 "gemma4"))
            (p-nomap (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #f #t 128 8 "gemma4"))
            (p-spoof (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 100000 1 "spoof"))
            (p-small (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 6 2 "coarse"))
            (p-neg   (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. -50 -10 #t #t -3 -1 'not-str)))
        (check (host-uma-weight-profile-verified-sparse-moe? p-g4) => #t)
        (check (host-uma-weight-profile-committed-pool-mib p-g4) => 14411)
        (check (host-uma-weight-profile-active-weights-mib p-g4) => 4261)
        (check (host-uma-weight-profile-active-working-set-mib p-g4) => 4901)
        (check (host-uma-weight-profile-arch-name p-g4) => "gemma4")
        ;; Packed monolithic MTLBuffer fails closed to 100% file weights
        (check (host-uma-weight-profile-verified-sparse-moe? p-pack) => #f)
        (check (host-uma-weight-profile-active-working-set-mib p-pack) => 14411)
        ;; Non-mmap fails closed to 100% file weights
        (check (host-uma-weight-profile-verified-sparse-moe? p-nomap) => #f)
        (check (host-uma-weight-profile-active-working-set-mib p-nomap) => 14411)
        ;; Anti-spoof 25% floor: ceil(13771 * 25 / 100) = 3443; + 640 = 4083
        (check (host-uma-weight-profile-active-weights-mib p-spoof) => 3443)
        (check (host-uma-weight-profile-active-working-set-mib p-spoof) => 4083)
        ;; Coarse MoE (3 * 2 >= 6) saturates to full file weights
        (check (host-uma-weight-profile-active-weights-mib p-small) => 13771)
        (check (host-uma-weight-profile-active-working-set-mib p-small) => 14411)
        ;; Negative / non-string inputs clamp safely to zero and empty string
        (check (host-uma-weight-profile-file-mib p-neg) => 0)
        (check (host-uma-weight-profile-kv-scratch-mib p-neg) => 0)
        (check (host-uma-weight-profile-active-working-set-mib p-neg) => 0)
        (check (host-uma-weight-profile-arch-name p-neg) => ""))
      ;; Custom POO prototype overriding dense-floor-pct / burst / anti-spoof floor
      (.def (CustomEst. @ HostUmaWeightResidencyEstimator.)
        dense-floor-pct: 10
        hot-expert-burst-factor: 2
        anti-spoof-weight-floor-pct: 40)
      (let ((p-cust (host-uma-compute-weight-profile CustomEst. 1000 100 #t #t 100 1 "custom")))
        (check (host-uma-weight-profile-active-weights-mib p-cust) => 400)
        (check (host-uma-weight-profile-active-working-set-mib p-cust) => 500)))

    (test-case "Hermetic GGUF binary header probe covers u8/u16/u32/i32/u64, suffix match, and fail-closed errors"
      (reset-host-uma-weight-profile-fault-count!)
      (let* ((g-u32 (%mk-gguf (list (%put-kv-str "general.architecture" "gemma4")
                                    (%put-kv-u32 "gemma4.expert_count" 128)
                                    (%put-kv-i32 "gemma4.expert_used_count" 8))))
             ;; Put expert_count BEFORE general.architecture to exercise %str-suffix? & u16/u8/u64 readers
             (g-suf (%mk-gguf (list (%put-kv-u64 "mixtral.expert_count" 64)
                                    (%put-kv-u16 "mixtral.expert_used_count" 4)
                                    (%put-kv-str "general.architecture" "mixtral"))))
             (g-u8  (%mk-gguf (list (%put-kv-str "general.architecture" "tiny")
                                    (%put-kv-u8 "tiny.expert_count" 16)
                                    (%put-kv-u8 "tiny.expert_used_count" 2))))
             (g-unk (%mk-gguf (list (%put-kv-str "general.architecture" "badvt")
                                    (%put-kv-str "badvt.expert_count" "not-uint"))))
             (g-bad (u8vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25))
             (g-shr (u8vector 71 71 85 70 3 0 0 0))
             (hstore (make-hermetic-host-storage-capability
                       (list (cons "gemma4.gguf" g-u32)
                             (cons "mixtral.gguf" g-suf)
                             (cons "tiny.gguf" g-u8)
                             (cons "badvt.gguf" g-unk)
                             (cons "badmagic.gguf" g-bad)
                             (cons "short.gguf" g-shr)))))
        (with-host-storage-capability hstore
          (lambda ()
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "gemma4.gguf")))
              (check (list a e u) => '("gemma4" 128 8)))
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "mixtral.gguf")))
              (check (list a e u) => '("mixtral" 64 4)))
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "tiny.gguf")))
              (check (list a e u) => '("tiny" 16 2)))
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "badvt.gguf")))
              (check (list a e u) => '("badvt" 0 0)))
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "badmagic.gguf")))
              (check (list a e u) => '("" 0 0)))
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "short.gguf")))
              (check (list a e u) => '("" 0 0)))
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "")))
              (check (list a e u) => '("" 0 0)))
            (let-values (((a e u) (host-uma-probe-gguf-header-moe "missing.gguf")))
              (check (list a e u) => '("" 0 0)))
            ;; End-to-end profile probe: default per-expert-sliced-gpu? is #f (fail-closed!)
            (let ((p-def (host-uma-probe-gguf-weight-profile "gemma4.gguf" 100))
                  (p-slc (host-uma-probe-gguf-weight-profile "gemma4.gguf" 100
                           read-only-mmap?: #t per-expert-sliced-gpu?: #t))
                  (p-nm  (host-uma-probe-gguf-weight-profile "gemma4.gguf" 100
                           read-only-mmap?: #f per-expert-sliced-gpu?: #t)))
              (check (host-uma-weight-profile-verified-sparse-moe? p-def) => #f)
              (check (host-uma-weight-profile-expert-count p-def) => 128)
              (check (host-uma-weight-profile-verified-sparse-moe? p-slc) => #t)
              (check (host-uma-weight-profile-verified-sparse-moe? p-nm) => #f)
              (check (host-uma-weight-profile-arch-name p-nm) => ""))))
        ;; Fault counter increments cleanly when storage capability raises an exception
        (let ((bad-store (.mix (.o provider-id: 'fault-storage
                                   file-exists?: (lambda _ #t)
                                   file-size: (lambda _ (error "boom-size"))
                                   open-input: (lambda _ (error "boom-open")))
                               hstore)))
          (with-host-storage-capability bad-store
            (lambda ()
              (let-values (((a e u) (host-uma-probe-gguf-header-moe "x.gguf")))
                (check (list a e u) => '("" 0 0)))
              (let ((p (host-uma-probe-gguf-weight-profile "x.gguf" 64)))
                (check (host-uma-weight-profile-file-mib p) => 1))))
          (check (>= (host-uma-weight-profile-fault-count) 2) => #t)
          (reset-host-uma-weight-profile-fault-count!)
          (check (host-uma-weight-profile-fault-count) => 0))
        (check (length (host-uma-weight-profile-slot-dependencies)) => 5)))))
