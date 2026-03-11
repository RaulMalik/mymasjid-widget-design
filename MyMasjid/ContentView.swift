//
//  ContentView.swift
//  MyMasjid
//
//  Created by do flame on 27/11/2024.
//

import SwiftUI
import MapKit
import WidgetKit
import CoreLocation
import WebKit

// MARK: - 1. API Data Models

struct APICountry: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
}

struct APICity: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
}

struct APIMosque: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let guidId: String
    let address: String?
    let city: String?
    let country: String?
    let zipCode: String?
    
    // API response wrapper
    struct Response: Codable {
        let model: [APIMosque]
    }
}

// Wrapper for Country/City Lists
struct APIListResponse<T: Codable>: Codable {
    let model: [T]
}

// MARK: - 2. View Model (Logic)

@MainActor
class MosqueSelectionViewModel: ObservableObject {
    // Data Sources
    @Published var countries: [APICountry] = []
    @Published var cities: [APICity] = []
    @Published var mosques: [APIMosque] = []
    
    // Selections
    @Published var selectedCountry: APICountry? {
        didSet {
            if let country = selectedCountry {
                fetchCities(countryId: country.id)
                selectedCity = nil // Reset lower levels
                selectedMosque = nil
            }
        }
    }
    
    @Published var selectedCity: APICity? {
        didSet {
            if let city = selectedCity, let country = selectedCountry {
                fetchMosques(countryId: country.id, cityId: city.id)
                selectedMosque = nil
            }
        }
    }
    
    @Published var selectedMosque: APIMosque? {
        didSet {
            if let mosque = selectedMosque {
                geocodeAndSave(mosque: mosque)
            }
        }
    }
    
    // UI State
    @Published var mapPosition: MapCameraPosition = .automatic
    @Published var mapMarkerCoordinate: CLLocationCoordinate2D?
    @Published var isLoading = false
    @Published var errorMessage: String?
    
    let appGroupIdentifier = "group.raulmalik.MyMasjid"
    
    init() {
        fetchCountries()
        loadSavedSelection()
    }
    
    // --- Networking ---
    
    func fetchCountries() {
        isLoading = true
        guard let url = URL(string: "https://time.my-masjid.com/api/Country/GetAllCountries") else { return }
        
        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            DispatchQueue.main.async {
                self?.isLoading = false
                if let data = data {
                    do {
                        let decoded = try JSONDecoder().decode(APIListResponse<APICountry>.self, from: data)
                        self?.countries = decoded.model.sorted { $0.name < $1.name }
                    } catch {
                        self?.errorMessage = "Failed to load countries"
                    }
                }
            }
        }.resume()
    }
    
    func fetchCities(countryId: Int) {
        isLoading = true
        guard let url = URL(string: "https://time.my-masjid.com/api/City/GetCitiesByCountryId?CountryId=\(countryId)") else { return }
        
        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            DispatchQueue.main.async {
                self?.isLoading = false
                if let data = data {
                    do {
                        let decoded = try JSONDecoder().decode(APIListResponse<APICity>.self, from: data)
                        self?.cities = decoded.model.sorted { $0.name < $1.name }
                    } catch {
                        self?.errorMessage = "Failed to load cities"
                    }
                }
            }
        }.resume()
    }
    
    func fetchMosques(countryId: Int, cityId: Int) {
        isLoading = true
        guard let url = URL(string: "https://time.my-masjid.com/api/Masjid/SearchMasjidByLocation?CountryId=\(countryId)&CityId=\(cityId)") else { return }
        
        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            DispatchQueue.main.async {
                self?.isLoading = false
                if let data = data {
                    do {
                        let decoded = try JSONDecoder().decode(APIMosque.Response.self, from: data)
                        self?.mosques = decoded.model
                    } catch {
                        self?.errorMessage = "Failed to load mosques"
                    }
                }
            }
        }.resume()
    }
    
    // --- Geocoding & Saving ---
    
    func geocodeAndSave(mosque: APIMosque) {
            let geocoder = CLGeocoder()
            let addressString = [mosque.address, mosque.city, mosque.country].compactMap { $0 }.joined(separator: ", ")
            
            geocoder.geocodeAddressString(addressString) { [weak self] placemarks, error in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    
                    if let coordinate = placemarks?.first?.location?.coordinate {
                        // 1. Move Map
                        withAnimation {
                            self.mapMarkerCoordinate = coordinate
                            self.mapPosition = .region(MKCoordinateRegion(
                                center: coordinate,
                                span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
                            ))
                        }
                    }
                    
                    // 2. Save to App Group for Widget
                    if let defaults = UserDefaults(suiteName: self.appGroupIdentifier) {
                        defaults.set(mosque.guidId, forKey: "user_selected_masjid_guid")
                        defaults.set(mosque.name, forKey: "user_selected_masjid_name")
                        print("Saved Mosque GUID: \(mosque.guidId)")
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                }
            }
        }
    
    func loadSavedSelection() {
        if let defaults = UserDefaults(suiteName: appGroupIdentifier),
           let savedName = defaults.string(forKey: "user_selected_masjid_name") {
            print("Loaded saved mosque: \(savedName)")
        }
    }
}

// MARK: - 3. Helper Views (WebView & Timings Screen)

struct WebView: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        // 1. Configure preferences
        let config = WKWebViewConfiguration()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        
        // 2. UI Configuration
        webView.isOpaque = false
        webView.backgroundColor = .black
        
        // 3. Disable scrolling (we will zoom to fit instead)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let request = URLRequest(url: url)
        uiView.load(request)
    }

    // Coordinator to handle Smart Scaling
    class Coordinator: NSObject, WKNavigationDelegate {
        var parent: WebView

        init(_ parent: WebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // 1. First, tell the website to be mobile-friendly (width-wise)
            let jsViewport = """
                var meta = document.createElement('meta');
                meta.name = 'viewport';
                meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
                var head = document.getElementsByTagName('head')[0];
                head.appendChild(meta);
            """
            webView.evaluateJavaScript(jsViewport, completionHandler: nil)
            
            // 2. Wait a moment for the content to render, then shrink to fit height
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                // Measure the full content height
                webView.evaluateJavaScript("document.body.scrollHeight") { (result, error) in
                    if let contentHeight = result as? CGFloat {
                        let windowHeight = webView.bounds.height
                        
                        // If content is taller than screen, zoom out
                        if contentHeight > windowHeight {
                            // Calculate exact scale needed (e.g., 0.85)
                            let scale = windowHeight / contentHeight
                            
                            // Apply scale, but don't go too small (limit to 60%)
                            let finalScale = max(scale, 0.60)
                            webView.pageZoom = finalScale
                        }
                    }
                }
            }
        }
    }
}

struct MosqueTimingsView: View {
    let guidId: String
    @Environment(\.dismiss) var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Background Web Content
            if let url = URL(string: "https://time.my-masjid.com/timingscreen/\(guidId)") {
                WebView(url: url)
                    .edgesIgnoringSafeArea(.all)
                    .background(Color.black)
            } else {
                Text("Invalid Mosque ID")
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
            }
            
            // "Back to Maps" Button
            Button(action: {
                dismiss()
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                    Text("Back to Maps")
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
                .cornerRadius(20)
                .shadow(radius: 4)
            }
            .padding(.leading, 20)
            .padding(.top, 60)
        }
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
    }
}

// MARK: - 4. Main View

struct ContentView: View {
    @StateObject private var viewModel = MosqueSelectionViewModel()
    @State private var isSheetPresented = true
    @State private var isShowingTimings = false
    
    var body: some View {
        ZStack(alignment: .bottom) {
            // A. Map View
            Map(position: $viewModel.mapPosition) {
                if let coordinate = viewModel.mapMarkerCoordinate, let mosque = viewModel.selectedMosque {
                    Marker(mosque.name, coordinate: coordinate)
                        .tint(.green)
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .edgesIgnoringSafeArea(.all)
            
            // B. Floating Buttons
            if !isSheetPresented {
                VStack(spacing: 12) {
                    // 1. Show Timings Button
                    if let _ = viewModel.selectedMosque {
                        Button(action: {
                            isShowingTimings = true
                        }) {
                            HStack {
                                Image(systemName: "clock.fill")
                                Text("Show Timings")
                            }
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding()
                            .frame(minWidth: 180)
                            .background(Color(red: 0.05, green: 0.2, blue: 0.1))
                            .cornerRadius(25)
                            .shadow(radius: 5)
                        }
                        .transition(.scale.combined(with: .opacity))
                    }
                    
                    // 2. Select Mosque Button
                    Button(action: { isSheetPresented = true }) {
                        HStack {
                            Image(systemName: "mosque.fill")
                            Text("Select Mosque")
                        }
                        .padding()
                        .frame(minWidth: 180)
                        .background(.ultraThinMaterial)
                        .cornerRadius(25)
                        .shadow(radius: 5)
                    }
                }
                .padding(.bottom, 50)
                .animation(.spring(), value: viewModel.selectedMosque)
            }
        }
        // Modal Sheet for Selection
        .sheet(isPresented: $isSheetPresented) {
            NavigationStack {
                VStack {
                    if viewModel.isLoading {
                        ProgressView().padding()
                    }
                    
                    List {
                        // 1. Country Picker
                        Section(header: Text("1. Select Country")) {
                            Picker("Country", selection: $viewModel.selectedCountry) {
                                Text("Select...").tag(nil as APICountry?)
                                ForEach(viewModel.countries) { country in
                                    Text(country.name).tag(country as APICountry?)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                        
                        // 2. City Picker
                        if let _ = viewModel.selectedCountry {
                            Section(header: Text("2. Select City")) {
                                Picker("City", selection: $viewModel.selectedCity) {
                                    Text("Select...").tag(nil as APICity?)
                                    ForEach(viewModel.cities) { city in
                                        Text(city.name).tag(city as APICity?)
                                    }
                                }
                                .pickerStyle(.navigationLink)
                            }
                        }
                        
                        // 3. Mosque List
                        if let _ = viewModel.selectedCity {
                            Section(header: Text("3. Select Mosque")) {
                                if viewModel.mosques.isEmpty && !viewModel.isLoading {
                                    Text("No mosques found in this city")
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(viewModel.mosques) { mosque in
                                        Button(action: {
                                            viewModel.selectedMosque = mosque
                                            isSheetPresented = false
                                        }) {
                                            HStack {
                                                VStack(alignment: .leading) {
                                                    Text(mosque.name)
                                                        .font(.headline)
                                                    if let address = mosque.address {
                                                        Text(address)
                                                            .font(.caption)
                                                            .foregroundStyle(.gray)
                                                    }
                                                }
                                                Spacer()
                                                if viewModel.selectedMosque?.id == mosque.id {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(.green)
                                                }
                                            }
                                        }
                                        .foregroundStyle(.primary)
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Setup")
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
        }
        // Full Screen Cover for Timings (WebView)
        .fullScreenCover(isPresented: $isShowingTimings) {
            if let mosque = viewModel.selectedMosque {
                MosqueTimingsView(guidId: mosque.guidId)
            }
        }
    }
}

#Preview {
    ContentView()
}
