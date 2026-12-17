// Pion interface adapter. Android passes the selected address from Java
// through mobileNet, avoiding dependencies on Go's internal zone cache.
package anet

import "net"

var Interfaces = net.Interfaces
var InterfaceAddrsByInterface = (*net.Interface).Addrs
