[
  "interface"
  "clients"
  "AdvRASrcAddress"
  "autoignoreprefixes"
  "nat64prefix"
  "prefix"
  "route"
  "RDNSS"
  "DNSSL"
  "DNR"
  "lowpanco"
  "abro"
] @keyword

[
  "MinRtrAdvInterval"
  "MaxRtrAdvInterval"
  "MinDelayBetweenRAs"
  "AdvLinkMTU"
  "AdvRAMTU"
  "AdvReachableTime"
  "AdvRetransTimer"
  "AdvCurHopLimit"
  "AdvDefaultLifetime"
  "AdvDefaultPreference"
  "HomeAgentPreference"
  "HomeAgentLifetime"
  "IgnoreIfMissing"
  "AdvSendAdvert"
  "AdvManagedFlag"
  "AdvOtherConfigFlag"
  "AdvSourceLLAddress"
  "AdvIntervalOpt"
  "AdvHomeAgentInfo"
  "AdvHomeAgentFlag"
  "AdvMobRtrSupportFlag"
  "AdvSNACRouterFlag"
  "RemoveAdvOnExit"
  "UnicastOnly"
  "UnrestrictedUnicast"
  "AdvRASolicitedUnicast"
  "AdvCaptivePortalAPI"
  "AdvOnLink"
  "AdvAutonomous"
  "AdvRouterAddr"
  "AdvDHCPv6PDPreferred"
  "DeprecatePrefix"
  "DecrementLifetimes"
  "AdvValidLifetime"
  "AdvPreferredLifetime"
  "Base6Interface"
  "Base6to4Interface"
  "AdvRoutePreference"
  "AdvRouteLifetime"
  "RemoveRoute"
  "AdvRDNSSPreference"
  "AdvRDNSSOpen"
  "AdvRDNSSLifetime"
  "FlushRDNSS"
  "AdvDNSSLLifetime"
  "FlushDNSSL"
  "AdvDNRPriority"
  "AdvDNRLifetime"
  "AdvDNRAddr"
  "AdvDNRSvcPort"
  "AdvDNRSvcAlpn"
  "AdvDNRSvcDohpath"
  "FlushDNR"
  "AdvContextLength"
  "AdvContextID"
  "AdvLifeTime"
  "AdvContextCompressionFlag"
  "AdvVersionLow"
  "AdvVersionHigh"
] @property

(ipv6_address) @constant
(negated_ipv6_address) @constant

(number) @number
(signed_number) @number
(decimal) @number.float

(boolean) @boolean

[
  (preference)
  (infinity)
] @constant.builtin

(string) @string

; wins over (string) above, since a later pattern takes precedence
(interface name: (string) @variable)

(comment) @comment

[
  "{"
  "}"
] @punctuation.bracket

[
  ";"
  "/"
] @punctuation.delimiter
