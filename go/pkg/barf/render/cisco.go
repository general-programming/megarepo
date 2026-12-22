package render

import (
	"strings"

	"github.com/general-programming/megarepo/go/pkg/barf/model"
)

// Cisco renders a Cisco IOS switch in the `network_devices` role. Port of
// network_devices/cisco.j2, i.e. common/cisco_ios.j2.
type Cisco struct{}

// Render returns the full IOS config text for h.
func (Cisco) Render(h *model.Host, n *model.Network, s SecretSource) (string, error) {
	if h.Role != "network_devices" {
		return "", noTemplateError(h)
	}
	return RenderCiscoIOS(IOSDeviceFromHost(h), n.Global, s)
}

// RenderCiscoIOS renders a NetBox-sourced IOS switch, the real entry point
// for the vendor; see ios.go on why it takes an IOSDevice.
func RenderCiscoIOS(d *IOSDevice, global model.GlobalMeta, s SecretSource) (string, error) {
	adminPassword, err := s.HostSecret(d.Hostname, "admin-password")
	if err != nil {
		return "", err
	}

	// common/shared_ios_common.j2.
	lines := []string{
		"hostname " + d.Hostname,
		// EOS carries its DNS domain as `dns domain` in eos.j2 instead.
		"ip domain-name " + iosDomainName,
		"enable password " + adminPassword,
		"user admin secret " + adminPassword + " privilege 15",
		"",
	}

	lines = append(lines, iosVLANStanzas(d)...)
	lines = append(lines, iosInterfaceStanzas(d)...)

	if d.DefaultRoute != "" {
		lines = append(lines,
			"ip route 0.0.0.0 0.0.0.0 "+d.DefaultRoute,
			"ip default-gateway "+d.DefaultRoute,
		)
	}

	lines = append(lines,
		"ntp server 0.pool.ntp.org",
		"ntp server 1.pool.ntp.org",
		// Discovery.
		"cdp run",
		"lldp run",
	)
	lines = append(lines, iosSNMP(d, global)...)
	lines = append(lines, "ip scp server enable")

	return strings.Join(lines, "\n") + "\n", nil
}
