;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published feature object for `(decode +structural-cone-spec)`.

(import (only-in :clan/poo/object .o)
        "oracle.ss")

(export (import: "oracle.ss")
        StructuralConeSpecFeatureExports.)

(def StructuralConeSpecFeatureExports.
  (.o (feature := 'structural-cone-spec)
      (make-structural-cone-oracle-iface := make-structural-cone-oracle-iface)
      (compile-request-structural-oracle := compile-request-structural-oracle)
      (extract-and-register-subturn-cones! := extract-and-register-subturn-cones!)
      (build-disjoint-jacobi-augmented-tree! := build-disjoint-jacobi-augmented-tree!)
      (default-cone-bank := default-subturn-causal-cone-bank)))
