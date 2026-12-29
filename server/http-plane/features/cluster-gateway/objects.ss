;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(http-plane +cluster-gateway)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 EpistemicEnvelopeContractMixin.))

(export ClusterGatewayPolicy.
        ClusterGatewayExports
        EnableClusterGateway
        formal-requirements)

(def formal-requirements
  '("REQ-IDWR-19" "REQ-IDWR-20" "REQ-IDWR-21" "REQ-IDWR-22" "REQ-IDWR-23"
    "REQ-IDWR-24" "REQ-IDWR-25" "REQ-IDWR-26" "REQ-IDWR-27" "REQ-IDWR-28"
    "REQ-IDWR-34"
    "REQ-CREP-1" "REQ-CREP-2" "REQ-CREP-3" "REQ-CREP-4" "REQ-CREP-5" "REQ-CREP-6"
    "REQ-SSPP-1" "REQ-SSPP-2" "REQ-SSPP-3" "REQ-SSPP-4" "REQ-SSPP-5" "REQ-SSPP-6"
    "REQ-SHP-1" "REQ-SHP-2" "REQ-SHP-3" "REQ-SHP-4" "REQ-SHP-5" "REQ-SHP-6"
    "REQ-CTG-1" "REQ-CTG-2" "REQ-CTG-3" "REQ-CTG-4" "REQ-CTG-5" "REQ-CTG-6"
    "REQ-MGW-1" "REQ-MGW-2" "REQ-MGW-3" "REQ-MGW-4" "REQ-MGW-5" "REQ-MGW-6" "REQ-MGW-7"
    "REQ-DCMC-1" "REQ-DCMC-2" "REQ-DCMC-3" "REQ-DCMC-4" "REQ-DCMC-5" "REQ-DCMC-6" "REQ-DCMC-7"
    "REQ-DCSI-1" "REQ-DCSI-2" "REQ-DCSI-3" "REQ-DCSI-4" "REQ-DCSI-5" "REQ-DCSI-6"
    "REQ-DCCP-1" "REQ-DCCP-2" "REQ-DCCP-3" "REQ-DCCP-4" "REQ-DCCP-5" "REQ-DCCP-6"
    "REQ-SBCP-1" "REQ-SBCP-2" "REQ-SBCP-3" "REQ-SBCP-4" "REQ-SBCP-5" "REQ-SBCP-6"
    "REQ-RSPC-1" "REQ-RSPC-2" "REQ-RSPC-3" "REQ-RSPC-4" "REQ-RSPC-5" "REQ-RSPC-6"
    "REQ-SSCC-1" "REQ-SSCC-2" "REQ-SSCC-3" "REQ-SSCC-4" "REQ-SSCC-5" "REQ-SSCC-6"
    "REQ-APSC-1" "REQ-APSC-2" "REQ-APSC-3" "REQ-APSC-4" "REQ-APSC-5" "REQ-APSC-6"
    "REQ-CCMS-1" "REQ-CCMS-2" "REQ-CCMS-3" "REQ-CCMS-4" "REQ-CCMS-5" "REQ-CCMS-6"
    "REQ-IMSC-1" "REQ-IMSC-2" "REQ-IMSC-3" "REQ-IMSC-4" "REQ-IMSC-5" "REQ-IMSC-6"
    "ADS-1" "ADS-2" "ADS-3" "ADS-4" "ADS-5" "ADS-6" "ADS-7" "ADS-8" "ADS-9"
    "REQ-EDVM-34" "REQ-EDVM-36"))

(.def (ClusterGatewayPolicy. self [EpistemicEnvelopeContractMixin.])
  feature-name:        'http-cluster-gateway
  implementation-name: 'emmu-cluster-router-and-mesh-http-gateway
  zero-ulp-exact?:     #t)

(def ClusterGatewayExports
  (force-object
    (.o (feature := 'cluster-gateway)
        (implementation := 'emmu-cluster-router-and-mesh-http-gateway)
        (policy := ClusterGatewayPolicy.)
        (formal-requirements := formal-requirements))))

(def (EnableClusterGateway (inherited :~ object?))
  (.o (:: self inherited)
                 (cluster-gateway := ClusterGatewayExports)))
