;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Contract for `(emmu-kv +kv-tiering-projection)`.

(import :std/sync/atomic
        (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract)
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine)

(export KvTieringProjectionScopeType
        FeatureContract
        register-server-emmu-kv-strata-driver!
        register-server-emmu-kv-tiering-driver!
        register-server-emmu-kv-disk-driver!
        register-server-emmu-kv-memory-policy-engine!
        active-server-emmu-kv-strata-driver
        active-server-emmu-kv-tiering-driver
        active-server-emmu-kv-disk-driver
        active-server-emmu-kv-memory-policy-engine)

(def %default-strata-tbl-box (make-atomic-box #f))

(def %default-strata-driver
  (force-object
    (.o install!:
          (lambda (n-layers n-routed-experts n-experts-per-tok expert-bytes)
            (let* ((hot-cap  (* n-layers (max 1 n-experts-per-tok) expert-bytes))
                   (warm-cap (* 2 hot-cap))
                   (tbl      (create-moe-strata-table n-layers n-routed-experts expert-bytes hot-cap warm-cap)))
              (atomic-box-set! %default-strata-tbl-box tbl (memory-order release))
              tbl))
        shutdown!:
          (lambda ()
            (let ((tbl (atomic-box-ref %default-strata-tbl-box (memory-order acquire))))
              (when (moe-strata-table? tbl) (moe-strata-close! tbl))
              (atomic-box-set! %default-strata-tbl-box #f (memory-order release))
              'stopped))
        ensure-default!:
          (lambda (_model (_budget-mb 0) (_floor-gov #f) (_lazy-handle #f))
            (atomic-box-ref %default-strata-tbl-box (memory-order acquire)))
        begin-wave!:
          (lambda (tbl seed (_batch-tokens 1) (_phase 'decode))
            (vector seed (and (moe-strata-table? tbl) (moe-strata-current-epoch tbl))))
        end-wave!:      (lambda (_tbl _receipt (_aborted? #f)) (void))
        wave-step!:     (lambda (_layer _active-count) #t)
        reclaim-idle!:  (lambda (_tbl (_model #f) (_reg #f)) 0)
        shed-and-evict!:(lambda (_take-mib) 0)
        telemetry:
          (lambda ((_model #f))
            (let ((tbl (atomic-box-ref %default-strata-tbl-box (memory-order acquire))))
              (hash ("wired" (moe-strata-table? tbl))))))))

(def %default-tiering-driver
  (force-object
    (.o hint-prefetch!:    (lambda (_st _sid _spine-hash _producer-key) #f)
        drive-prefetches!: (lambda (_st _active) 0)
        offload-cold!:     (lambda (_st _need-blocks) 0)
        restore-to-hbm!:   (lambda (_st _entry _is-session? _max-blks _now) #f)
        admit-headroom!:   (lambda (_st _req _active _now _active-wave-ms _itl-budget-ms) #t)
        tiering-metrics:   (lambda (_st) (hash)))))

(def %default-disk-driver
  (force-object (.o disk-metrics: (lambda () (hash)))))

(def %default-memory-policy-engine
  (force-object (.o (feature-name := 'memory-governor-policy))))

(def %strata-driver-box        (make-atomic-box %default-strata-driver))
(def %tiering-driver-box       (make-atomic-box %default-tiering-driver))
(def %disk-driver-box          (make-atomic-box %default-disk-driver))
(def %memory-policy-engine-box (make-atomic-box %default-memory-policy-engine))

(def (register-server-emmu-kv-strata-driver! (drv :~ object?)) => :void
  (force-object drv)
  (atomic-box-set! %strata-driver-box drv (memory-order release)) (void))
(def (register-server-emmu-kv-tiering-driver! (drv :~ object?)) => :void
  (force-object drv)
  (atomic-box-set! %tiering-driver-box drv (memory-order release)) (void))
(def (register-server-emmu-kv-disk-driver! (drv :~ object?)) => :void
  (force-object drv)
  (atomic-box-set! %disk-driver-box drv (memory-order release)) (void))
(def (register-server-emmu-kv-memory-policy-engine! (eng :~ object?)) => :void
  (force-object eng)
  (atomic-box-set! %memory-policy-engine-box eng (memory-order release)) (void))

(def (active-server-emmu-kv-strata-driver)
  (atomic-box-ref %strata-driver-box (memory-order acquire)))
(def (active-server-emmu-kv-tiering-driver)
  (atomic-box-ref %tiering-driver-box (memory-order acquire)))
(def (active-server-emmu-kv-disk-driver)
  (atomic-box-ref %disk-driver-box (memory-order acquire)))
(def (active-server-emmu-kv-memory-policy-engine)
  (atomic-box-ref %memory-policy-engine-box (memory-order acquire)))

(def KvTieringProjectionScopeType
  (make-feature-scope-contract
    'emmu-kv/kv-tiering-projection
    'kv-tiering-projection
    'kv-tiering-projection
    'delc-merkle-strata-tiering-poo-projection
    required-export-slot: 'plane-proto))

(def FeatureContract KvTieringProjectionScopeType)
