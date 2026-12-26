{ config, ... }:
{
  flake.dns = {
    org.scottylabs.RECORDS.mail.scottylabs-org-spf = {
      type = "TXT";
      target = ''"v=spf1 include:_spf.mx.cloudflare.net include:_spf.google.com ~all"'';
      comment = "Cloudflare Email Routing and Google Workspace SPF";
    };

    org.scottylabs._domainkey.google.RECORDS.mail.scottylabs-org-dkim = {
      type = "TXT";
      target = ''"v=DKIM1; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAoEeaoM8594pgvtdYlW/sao0Vcr+QPjw34LNdN9fiCIb7dNG19ITGxilAtotIf3UNKGPweNkK0fzbCIhq3YNamME/gZk7Si13cpZIrH0U5WVc22L+M+6sYm948IYlvIzwo0mKXhhV8wxuG6eleuYUx2VgVZRQH+G76HOx9NQKjmn+o9iHm7VrvFIn+WaI8H2dg" "8XLySZG/Cl5FFdywX9Xq/evdMUiKAusA5jekJb5kKUBhb4lsHi1irHS1tENZ7O9K9h6xvlOQZSyNGm1tP2oHCCh1WX9lpOQAIbC4OfbmN48Ls3P5bkHkGkZOPMVJOTmrJ3RnHViE3rUooBciFK9WQIDAQAB"'';
      comment = "Google Workspace DKIM";
    };

    org.scottylabs._dmarc.RECORDS.mail.scottylabs-org-dmarc = {
      type = "TXT";
      target = ''"v=DMARC1; p=reject;"'';
      comment = "DMARC";
    };

    dev.scottylabs.RECORDS.mail.scottylabs-dev-mx = {
      type = "MX";
      target = "smtp.google.com";
      priority = 1;
      comment = "Google Workspace inbound mail";
    };

    dev.scottylabs.RECORDS.mail.scottylabs-dev-spf = {
      type = "TXT";
      target = ''"v=spf1 include:_spf.google.com ~all"'';
      comment = "Google Workspace SPF";
    };

    dev.scottylabs._domainkey.google.RECORDS.mail.scottylabs-dev-dkim = {
      type = "TXT";
      target = ''"v=DKIM1;k=rsa;p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEArR/9dmGEsI0nXrE8CsC6m5EmuubBL7Zbxh0YHX+/7z6NScAVfqFV6/2AsnBkg//IBju1PCd7+TP02c04M/F6NYxFI4djiGH/I/xWpYWLMLIOzLVljnXBwvP8JCGZ6YtyRmy60yssjZUgto/+PZhyTI2/am0Wv9C9yjniNMqAQmL28i80F+ExIMwEyjPuI9XFG9m" "8GmET9ofQhOXKHOZ/0EM/EoSVwnCCGtRSdK1Qqach014tbSJztaJi/4tm8Sc0DQj+S2BU081aWBIXvQDm9nNB1Zl5CZiiUm1pIXXtcw/wZZFHNwc7okCxzAP/U1WnH8utefnyBsS3LzXlZ9ZOAwIDAQAB"'';
      comment = "Google Workspace DKIM";
    };

    dev.cmu._dmarc.RECORDS.mail.cmu-dev-dmarc = {
      type = "TXT";
      target = ''"v=DMARC1; p=reject;"'';
      comment = "DMARC";
    };

    com.cmustudy.updates._domainkey.resend.RECORDS.mail.cmustudy-com-resend-dkim = {
      type = "TXT";
      target = ''"p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCuuTrpqTvLhJ9waEB2b+i18R0a0UWPnP0H2iNRHO/7mApFmuZxPhN0kAQqM0fscrH1+8Ox+QX0wBWaw1jGyLfIVv3GvFPFyQYjxpZek2j3JHzUMhZ6zUSvc2ipv8a/Aphneu8KdN5blCLKGxB6m4CFoL1KNpiaaB/m3uqh4RGV8QIDAQAB"'';
      comment = "Resend DKIM";
    };
  };

  tofu.mail = {
    cloudflare.token = "terranix-mail";

    resource.cloudflare_email_sending_subdomain = {
      cmu-dev = {
        zone_id = config.dns.zones."cmu.dev";
        name = "cmu.dev";
      };
      scottylabs-org = {
        zone_id = config.dns.zones."scottylabs.org";
        name = "scottylabs.org";
      };
    };
  };
}
