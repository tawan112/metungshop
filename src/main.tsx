import React from 'react';import{createRoot}from'react-dom/client';import App from'./ui';import'./index.css';import{registerSW}from'virtual:pwa-register';
registerSW({immediate:true,onNeedRefresh(){window.dispatchEvent(new Event('pwa-update'))}});createRoot(document.getElementById('root')!).render(<React.StrictMode><App/></React.StrictMode>);
