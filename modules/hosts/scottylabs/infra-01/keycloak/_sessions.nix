# Session and token lifetimes shared by the scottylabs and terrier realms
{
  sso_session_idle_timeout = "24h";
  sso_session_max_lifespan = "168h";
  offline_session_idle_timeout = "720h";
  offline_session_max_lifespan = "1440h";
  offline_session_max_lifespan_enabled = false;
  access_token_lifespan = "5m";
}
