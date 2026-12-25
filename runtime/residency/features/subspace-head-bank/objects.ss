;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +subspace-head-bank)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./bank.ss"
        "./scorer.ss"
        "./governor.ss")

(export EmmuKvSubspaceHeadBankExports
        EnableEmmuKvSubspaceHeadBank
        make-subspace-head-bank-iface)

(defstruct subspace-head-bank-adapter () final: #t)

(defmethod {create-bank subspace-head-bank-adapter}
  (lambda (_self max-slots idle-ttl-ms)
    (new-i8mm-head-bank max-slots: max-slots idle-ttl-ms: idle-ttl-ms)))

(defmethod {acquire! subspace-head-bank-adapter}
  (lambda (_self bk tenant-u32 vocab-size hidden-dim req-reqs req-cands)
    (i8mm-head-bank-acquire! bk tenant-u32 vocab-size hidden-dim req-reqs req-cands)))

(defmethod {release! subspace-head-bank-adapter}
  (lambda (_self bk lease)
    (i8mm-head-bank-release! bk lease)))

(defmethod {reap-idle! subspace-head-bank-adapter}
  (lambda (_self bk ttl-override now-override)
    (i8mm-head-bank-reap-idle! bk ttl-ms: ttl-override now-ms: now-override)))

(defmethod {trim-to-bytes! subspace-head-bank-adapter}
  (lambda (_self bk target-bytes)
    (i8mm-head-bank-trim-to-bytes! bk target-bytes)))

(defmethod {byte-telemetry subspace-head-bank-adapter}
  (lambda (_self bk)
    (i8mm-head-bank-byte-telemetry bk)))

(defmethod {drain! subspace-head-bank-adapter}
  (lambda (_self bk)
    (i8mm-head-bank-drain! bk)))

(defmethod {telemetry subspace-head-bank-adapter}
  (lambda (_self bk)
    (i8mm-head-bank-telemetry bk)))

(defmethod {create-governor subspace-head-bank-adapter}
  (lambda (_self bk static-max-bytes fallback-bytes headroom-bps min-reserve-bytes uma-probe-fn)
    (new-head-bank-governor
      bank: bk
      static-max-bytes: static-max-bytes
      fallback-bytes: fallback-bytes
      headroom-bps: headroom-bps
      min-reserve-bytes: min-reserve-bytes
      uma-probe-fn: uma-probe-fn)))

(defmethod {governor-effective-budget subspace-head-bank-adapter}
  (lambda (_self gov)
    (head-bank-governor-effective-budget gov)))

(defmethod {governor-trim! subspace-head-bank-adapter}
  (lambda (_self gov target-override)
    (head-bank-governor-trim! gov target-bytes: target-override)))

(defmethod {governor-telemetry subspace-head-bank-adapter}
  (lambda (_self gov)
    (head-bank-governor-telemetry gov)))

(def (make-subspace-head-bank-iface)
  (SubspaceHeadBankIface (make-subspace-head-bank-adapter)))

(def EmmuKvSubspaceHeadBankExports
  (.o (feature := 'emmu-kv-subspace-head-bank)
      (implementation := 'emmu-kv-resident-subspace-head-bank-scorer-and-governor)
      (library := 'tao3k/kontinuum/runtime/residency/features/subspace-head-bank/interface)
      (subspace-head-bank-iface := (make-subspace-head-bank-iface))
      (new-i8mm-head-bank := new-i8mm-head-bank)
      (acquire! := i8mm-head-bank-acquire!)
      (release! := i8mm-head-bank-release!)
      (reap-idle! := i8mm-head-bank-reap-idle!)
      (trim-to-bytes! := i8mm-head-bank-trim-to-bytes!)
      (byte-telemetry := i8mm-head-bank-byte-telemetry)
      (drain! := i8mm-head-bank-drain!)
      (telemetry := i8mm-head-bank-telemetry)
      (run-resident-sparse-q6k-cegar-step! := run-resident-sparse-q6k-cegar-step!)
      (make-resident-wavefront-scorer := make-resident-wavefront-scorer)
      (new-head-bank-governor := new-head-bank-governor)
      (probe-governed-emmu-cap-matrix := probe-governed-emmu-cap-matrix)
      (governor-effective-budget := head-bank-governor-effective-budget)
      (governor-acquire! := head-bank-governor-acquire!)
      (governor-release! := head-bank-governor-release!)
      (governor-trim! := head-bank-governor-trim!)
      (governor-drain! := head-bank-governor-drain!)
      (governor-telemetry := head-bank-governor-telemetry)
      (benchmark-amortization! := benchmark-resident-subspace-head-amortization!)))

(def (EnableEmmuKvSubspaceHeadBank (inherited :~ object?))
  (.o (:: self inherited)
      (subspace-head-bank := EmmuKvSubspaceHeadBankExports)))
