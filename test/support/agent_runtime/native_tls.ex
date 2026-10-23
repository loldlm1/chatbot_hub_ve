defmodule AgenticAssistantPlatformVe.AgentRuntime.NativeTLS do
  @moduledoc false
  def certificate! do
    directory = Path.join(System.tmp_dir!(), "ve-agent-tls-#{System.unique_integer([:positive])}")
    File.mkdir!(directory)
    File.chmod!(directory, 0o700)
    cert = Path.join(directory, "cert.pem")
    key = Path.join(directory, "key.pem")
    ca = Path.join(directory, "ca.pem")
    ca_key = Path.join(directory, "ca-key.pem")
    csr = Path.join(directory, "leaf.csr")
    extensions = Path.join(directory, "extensions.cnf")

    File.write!(
      extensions,
      "subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n"
    )

    {_, 0} =
      System.cmd(
        "openssl",
        [
          "req",
          "-x509",
          "-newkey",
          "rsa:2048",
          "-nodes",
          "-keyout",
          ca_key,
          "-out",
          ca,
          "-days",
          "1",
          "-subj",
          "/CN=VE owned test CA",
          "-addext",
          "basicConstraints=critical,CA:TRUE"
        ],
        stderr_to_stdout: true
      )

    {_, 0} =
      System.cmd(
        "openssl",
        [
          "req",
          "-new",
          "-newkey",
          "rsa:2048",
          "-nodes",
          "-keyout",
          key,
          "-out",
          csr,
          "-subj",
          "/CN=localhost"
        ],
        stderr_to_stdout: true
      )

    {_, 0} =
      System.cmd(
        "openssl",
        [
          "x509",
          "-req",
          "-in",
          csr,
          "-CA",
          ca,
          "-CAkey",
          ca_key,
          "-set_serial",
          "1",
          "-out",
          cert,
          "-days",
          "1",
          "-extfile",
          extensions
        ],
        stderr_to_stdout: true
      )

    File.chmod!(key, 0o600)
    File.chmod!(ca_key, 0o600)
    %{directory: directory, cert: cert, key: key, ca: ca}
  end
end
