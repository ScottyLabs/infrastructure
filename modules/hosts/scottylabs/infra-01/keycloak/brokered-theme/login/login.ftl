<#-- Identity providers without the password form -->
<#import "template.ftl" as layout>
<#assign fallback = "">
<#if message?? && social?? && social.providers??>
    <#list social.providers as p>
        <#if p.alias == message.summary><#assign fallback = p.loginUrl></#if>
    </#list>
</#if>
<@layout.registrationLayout displayMessage=(fallback == "") displayInfo=false; section>
    <#if section = "header">
        <#if fallback != ""><meta http-equiv="refresh" content="0;url=${fallback}"></#if>
        ${msg("loginAccountTitle")}
    <#elseif section = "socialProviders">
        <#if social?? && social.providers?has_content>
            <div id="kc-social-providers" class="${properties.kcFormSocialAccountSectionClass!}">
                <ul class="${properties.kcFormSocialAccountListClass!}">
                    <#list social.providers as p>
                        <li>
                            <a data-once-link data-disabled-class="${properties.kcFormSocialAccountListButtonDisabledClass!}" id="social-${p.alias}"
                                    class="${properties.kcFormSocialAccountListButtonClass!}" type="button" href="${p.loginUrl}">
                                <#if p.iconClasses?has_content>
                                    <i class="${properties.kcCommonLogoIdP!} ${p.iconClasses!}" aria-hidden="true"></i>
                                    <span class="${properties.kcFormSocialAccountNameClass!} kc-social-icon-text">${p.displayName!}</span>
                                <#else>
                                    <span class="${properties.kcFormSocialAccountNameClass!}">${p.displayName!}</span>
                                </#if>
                            </a>
                        </li>
                    </#list>
                </ul>
            </div>
        </#if>
    </#if>
</@layout.registrationLayout>
