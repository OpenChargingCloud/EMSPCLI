/*
 * Copyright (c) 2014-2026 GraphDefined GmbH <achim.friedland@graphdefined.com>
 * This file is part of EMSP <https://github.com/OpenChargingCloud/EMSP>
 *
 * Licensed under the Affero GPL license, Version 3.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.gnu.org/licenses/agpl.html
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

#region Usings

using cloud.charging.open.EMSP.CommandLine;
using cloud.charging.open.EMSP.Configuration;

using cloud.charging.open.protocols.WWCP.Node.CommandLine;
using cloud.charging.open.protocols.WWCP.Node.Configuration;

// Inside this namespace "EMSP" is the namespace and not the class, so the
// class needs a name of its own here.
using Provider = cloud.charging.open.EMSP.EMSP;

#endregion

namespace cloud.charging.open.EMSP.CLI
{

    /// <summary>
    /// One e-mobility service provider, with its web interface and a prompt,
    /// until 'quit', Ctrl+C or SIGTERM.
    /// </summary>
    /// <remarks>
    /// What every kind of node's program does is the node's: the switches and
    /// the words -h explains them with, why it could not be set up or could not
    /// start, what goes into the certificate store, the banner and the prompt.
    /// What is left here is the EMSP's: what its configuration holds, which of
    /// its certificates it uses, where its contracts are, and what its banner
    /// says of OCPI and of the contracts.
    /// </remarks>
    public class Program
    {

        #region (private static) Usage

        /// <summary>
        /// What -h shows: every node's switches, in an EMSP's words, which of
        /// its certificates it uses, and where its contracts are.
        /// </summary>
        private static readonly NodeUsage Usage = new (

            Program:            "EMSPCLI",
            Kind:               Provider.EMSPKind,
            DefaultPort:        Provider.DefaultHTTPPort,
            FrontendSources:    "libs/EMSP/EMSP/Frontend",

            ConfigurationSays:  "where the name servers, the time servers and the OCPI identity of this EMSP live (default: " +
                               $"{WWCPConfigFile.DefaultFileName} below the repository root). Without the file the EMSP runs on " +
                               $"the system defaults and is {OCPIConfiguration.DefaultCountryCode}-{OCPIConfiguration.DefaultPartyId} " +
                                "in OCPI; the DNS and NTS pages of the web interface write the name and time servers into it, " +
                                "and every change there takes effect at once. Who this EMSP is in OCPI is read once, at the " +
                                "start. The roaming partners and the tokens are not in it: the OCPI library keeps them in files " +
                               $"of its own below {Provider.OCPIDirectoryName}/ beside it, where the web interface puts them.",

            Synopsis:           [ $"[{Provider.OCPISocketSwitch}]" ],

            AfterTheWebInterface: [
                "OCPI:",
                .. NodeUsage.Switch(Provider.OCPISocketSwitch,
                                    $"with --systemd-socket, the WebSocket port of OCPI ({Provider.DefaultWebSocketPort}, on every address) " +
                                     "is held by the .socket unit as well. Only where the \"webSocketServer\" section of the configuration " +
                                     "file switches it on: a socket nobody takes is a warning in the journal. Elsewhere it does nothing."),
                ""
            ],

            CertificateKinds:   Provider.StoredCertificateKinds,
            CertificatesSays:   "tlsServerIdentity is presented by the web interface with --https (\"web\") and by the OCPI " +
                                "WebSocket server (\"ocpi\"); tlsIdentity is presented on outbound connections to CPOs. " +
                                "v2gRoot, moRoot, oemRoot and clientRoot are kept, and no chain is checked against them here yet.",

            BeforeTheLog:       [
                                    "Contracts and charging tickets:",
                                    .. NodeUsage.Wrap("The MO root, its two sub-CAs, every contract certificate issued to a driver, " +
                                                      "the account CA, the charging ticket issuer(s) and the CPO operator roots " +
                                                     $"live below {Provider.PKIDirectoryName}/ beside the configuration file, made at " +
                                                      "the first start and kept - with their private keys, and so not in the " +
                                                      "certificate store. A \"contracts\" section of the configuration file may switch " +
                                                      "driver sign-up off (\"selfSignUp\": false), require operator approval " +
                                                      "(\"approveDrivers\": true), change contract validity (\"validityDays\"), and " +
                                                      "configure charging ticket limits, conditions, offline profiles, signature " +
                                                      "algorithms and status list validity (\"ticketLimits\", \"ticketConditions\", " +
                                                      "\"offlineTickets\", \"signatureAlgorithms\", \"ticketStatusHours\").",
                                                      "  ",
                                                      "  "),
                                    ""
                                ]

        );

        #endregion


        public static async Task<Int32> Main(String[] Arguments)
        {

            Console.OutputEncoding = System.Text.Encoding.UTF8;

            #region Arguments

            // Every node's switches, and --ocpi-socket, which says something to
            // --systemd-socket alone: on the command line of the service it is
            // taken and does nothing.
            var arguments = NodeArguments.Parse(Arguments);

            // Reject unknown switches before Refused(), because --systemd-unit and
            // --systemd-socket return 0 from Refused() directly: a typo such as
            // --ocpi-sockt would otherwise silently produce a broken unit.
            if (!arguments.WantsHelp && arguments.Problem is null)
                foreach (var word in arguments.Rest)
                    if (word != Provider.OCPISocketSwitch)
                        return NodeArguments.Unknown(word, Usage);

            if (arguments.Refused(Usage, MoreListens: Provider.SystemdListensOf(arguments.Rest)) is Int32 refused)
                return refused;

            // Not bin/, where the next "dotnet clean" would take this EMSP's
            // password with it - nor, since the OCPI files and the contracts
            // go beside the configuration file, its roaming partners and its
            // MO root.
            var root = NodeProgram.RepositoryRoot("EMSPCLI.slnx");

            #endregion

            #region The EMSP

            Provider emsp;

            try
            {
                emsp = new Provider(
                           HTTPHostname:      arguments.HTTPHostname,
                           HTTPPort:          arguments.Port,
                           AccountsPath:      arguments.AccountsPathBelow(root),
                           ConfigFile:        new WWCPConfigFile(arguments.ConfigFilePathBelow(root)),
                           Frontend:          arguments.Frontend,
                           CertificatesPath:  arguments.CertificatesPath,
                           ConsoleLogLevel:   arguments.ConsoleLogLevel,
                           LogPath:           arguments.LogPathBelow(root),
                           BridgeDebugLog:    !arguments.NoTrace,
                           SSH:               arguments.SSH,
                           Web:               arguments.Web
                       );
            }
            catch (Exception e)
            {
                return NodeProgram.CouldNotBeSetUp(Provider.EMSPKind, e, arguments.Verbose);
            }

            await using (emsp)
            {

                if (emsp.ImportCertificates(arguments, out _) is Int32 notImported)
                    return notImported;

                if (arguments.ListCertificates)
                    emsp.ListCertificates();

                if (await emsp.Started(arguments.Verbose) is Int32 notStarted)
                    return notStarted;

                #region What somebody who just started this needs to know

                foreach (var line in emsp.Banner(
                                         OfTheKind: [
                                             ("OCPI party",     $"{emsp.PartyIdText} ({emsp.BusinessDetails.Name})"),
                                             ("OCPI versions",  $"{emsp.OCPIVersionsURL} ({String.Join(", ", emsp.OCPIVersions.Select(version => version.Label))})"),
                                             ("roaming",        $"{emsp.RemotePartyCount} partner(s), {emsp.TokenCount} token(s) in {emsp.OCPIDirectory}"),
                                             ("MO root",        $"{emsp.ContractCA.RootTrustPath}{(emsp.ContractCA.WasCreated ? " (made just now)" : "")}"),
                                             ("contracts",      $"{emsp.ContractCount} issued, {emsp.ContractValidity.TotalDays:F0} days each, in {emsp.Contracts.Directory}"),
                                             ("ticket issuer",  $"{emsp.TicketIssuer.CertificatePath} ({emsp.TicketIssuer.Algorithm.Name}{(emsp.TicketIssuer.WasCreated ? ", made just now" : "")})"),
                                             ("tickets",        $"{emsp.AccountCertificates.All.Count} account key(s), {emsp.IssuedTickets.All.Count} ticket(s) issued"),
                                             ("drivers",        emsp.SelfSignUpEnabled
                                                                    ? $"sign up at {emsp.SignUpURL}{(emsp.ApproveDrivers ? " (operator approval required)" : "")}"
                                                                    : "sign-up switched off; accounts are made by an administrator")
                                         ]))
                    Console.WriteLine(line);

                #endregion

                #region The command line, until 'quit', Ctrl+C or SIGTERM

                // The node's: a prompt where somebody can type, and waiting
                // where nobody can, with the log sharing the screen.
                await new EMSPCLI(emsp).RunUntilStopped();

                #endregion

            }

            #endregion

            return 0;

        }

    }

}
