// @vitest-environment jsdom
import React from 'react'
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, fireEvent, cleanup, within } from '@testing-library/react'
import '@testing-library/jest-dom/vitest'
import DriverPage from '../Screens/DriverPage'
import Profile from '../Screens/profile'
vi.mock('../Screens/incidentReport', () => ({ default: ({onDone}) => <button onClick={onDone}>Mock incident close</button> }))
vi.mock('../Screens/reportIssue', () => ({ default: ({user,profile,onDone}) => <button onClick={onDone}>{user === null && profile === null ? 'Mock public maintenance close' : 'Wrong mode'}</button> }))
afterEach(cleanup)
describe('Driver navigation', () => {
  it('DR-UT-FE-01 returns to welcome page', () => { const back=vi.fn(); render(<DriverPage onBack={back}/>); fireEvent.click(screen.getByRole('button',{name:'Volver al inicio'})); expect(back).toHaveBeenCalledOnce() })
  it('DR-UT-FE-02 opens and closes incident form', () => { render(<DriverPage/>); fireEvent.click(within(screen.getByRole('heading',{name:'Reporte de incidentes'}).closest('article')).getByRole('button')); fireEvent.click(screen.getByText('Mock incident close')); expect(screen.getByText('Acceso para conductores')).toBeInTheDocument() })
  it('DR-UT-FE-03 opens public maintenance form', () => { render(<DriverPage/>); fireEvent.click(within(screen.getByRole('heading',{name:'Reporte de mantenimiento'}).closest('article')).getByRole('button')); fireEvent.click(screen.getByText('Mock public maintenance close')); expect(screen.getByText('Acceso para conductores')).toBeInTheDocument() })
})
describe('Profile', () => {
 const props={activePage:'profile',profile:{first_name:'Ana',last_name:'Test',second_last_name:'Example',departments:{name:'Works'},is_active:true},user:{email:'ana@example.test'},initials:'AT',displayName:'Ana Test',roleLabel:'Directora'}
 it('PR-UT-FE-01 displays account details',()=>{render(<Profile {...props}/>); for(const value of ['Ana Test Example','ana@example.test','Works','Activa']) expect(screen.getByText(value)).toBeInTheDocument()})
 it('PR-UT-FE-02 displays inactive account',()=>{render(<Profile {...props} profile={{is_active:false}}/>);expect(screen.getByText('Inactiva')).toBeInTheDocument();expect(screen.getByText('No registrado')).toBeInTheDocument()})
 it('PR-UT-FE-03 navigates to account settings and information',()=>{const navigate=vi.fn();render(<Profile {...props} activePage="profileMenu" navigate={navigate}/>);fireEvent.click(screen.getByRole('button',{name:/Mi información/}));fireEvent.click(screen.getByRole('button',{name:/Configuración/}));expect(navigate.mock.calls).toEqual([['profile'],['accountSettings']])})
 it('PR-UT-FE-04 signs out',()=>{const onSignOut=vi.fn();render(<Profile {...props} onSignOut={onSignOut}/>);fireEvent.click(screen.getByRole('button',{name:/Cerrar sesión/}));expect(onSignOut).toHaveBeenCalledOnce()})
})
